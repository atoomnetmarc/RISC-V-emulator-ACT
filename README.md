This repository runs the [RISC-V Architectural Certification Tests](https://github.com/riscv/riscv-arch-test) (ACT) on my [RISC-V emulator](https://github.com/atoomnetmarc/RISC-V-emulator), using its [Linux implementation](https://github.com/atoomnetmarc/RISC-V-emulator-Native). I made it for my own use.

# Quickstart

Build the container image once:

```bash
cd ../RISC-V-emulator-Tools-Container && podman build -t riscv-emulator-tools-container .
```

Start the server (stays in the foreground):

```bash
scripts/act_container.sh
```

In a second terminal, build the emulator binary and start a client:

```bash
pio run -e RV32I -d ../RISC-V-emulator-Native
PYTHONPATH=client python -m actwork --server http://127.0.0.1:8000 \
  --ini ../RISC-V-emulator-Native/platformio_isa-extension-combination_env.ini \
  --smoke '^rv32i$' --tag gcc \
  --load-base 0x80000000 --halt-address 0x20000000 \
  --run '../RISC-V-emulator-Native/binaries/gcc/{env} {binary}'
```

Watch live progress at http://127.0.0.1:8000/ and the failure report at http://127.0.0.1:8000/report.

# Architecture

The system has two parts:

- **Server** (`server/`, Python standard library only): runs in the container, together with the ACT framework. It hands out the tests and stores the results.
- **Client** (`client/`): runs on the host or on a remote machine, next to the device under test (DUT). It gets work over HTTP, runs it on the DUT and sends the raw output back.

The DUT is the native emulator, an AVR simulated by simavr, or real hardware. The API is described in `server/static/openapi.yaml`.

`scripts/act_container.sh` starts the container. The only program it needs on the host is `podman`.

| Command | Result |
| :-- | :-- |
| `scripts/act_container.sh` | Starts the server on `ACT_PORT` (default 8000) |
| `scripts/act_container.sh <command>` | Runs the command in the container |
| `scripts/act_container.sh --print` | Prints the exact `podman` command |

The script uses the local image when there is one, and otherwise pulls it. It sets `INI_FILE` to the ini file in the emulator repository and mounts these directories:

| Host | Container |
| :-- | :-- |
| this repository | `/act` |
| the emulator repository | `/emulator` |
| `work/` in this repository | `work/` of the ACT framework, so ELFs, state, summaries and logs are stored on the host |

The container runs at low priority (nice 19, cgroup weight 2). It uses every core when the machine is idle and gives way to other work.

# Client

Run one client per DUT. The client:

1. Reads the ini file and selects the ISA strings.
2. Sends the batch and its generation settings to the server.
3. Repeats for each test: claim it, run it on the DUT, send the output.

Select the tests with one of these options, followed by an optional filter regex:

- `--full`: every environment
- `--smoke`: only the environments marked `# smoke`

`--run` is the shell command that runs one test, so any DUT works. It has two placeholders:

- `{env}`: the PlatformIO environment of the config, e.g. `RV32IA`. Each config runs on its own binary.
- `{binary}`: the test binary

The tests check themselves. Each test compares its results with the reference signature on the DUT and prints `RVCP-SUMMARY: TEST PASSED` or `TEST FAILED` on the console. The server reads the result from that line.

`--lease-seconds` is also the time limit of a test. When it expires, the client stops the DUT and the test fails because there is no result.

```bash
PYTHONPATH=client python -m actwork --server http://127.0.0.1:8000 \
  --ini ../RISC-V-emulator-Native/platformio_isa-extension-combination_env.ini \
  --full '^RV32IM' --tag gcc-13 \
  --load-base 0x80000000 --halt-address 0x20000000 \
  --run './binaries/gcc/{env} {binary}'
```

To test binaries from another compiler, build them in the emulator repository. For example, `python3 cmake/run-matrix.py clang` writes to `binaries/clang/`. Then point `--run` at that directory and choose a matching `--tag`:

```bash
PYTHONPATH=client python -m actwork --server http://127.0.0.1:8000 \
  --ini ../RISC-V-emulator-Native/platformio_isa-extension-combination_env.ini \
  --smoke '^rv32i$' --tag clang \
  --load-base 0x80000000 --halt-address 0x20000000 \
  --run '../RISC-V-emulator-Native/binaries/clang/{env} {binary}'
```

You can restart a client without losing results. Claims expire after `--lease-seconds`, and the server then hands out those tests again.

# Results

The server stores results per `(config, tag)` pair in `work/<config>/<tag>/`: `state.json`, `generation.json`, `summary.log` and `logs/`.

A test that has a result does not run again. To run tests again, remove their results first:

```bash
make reset-failed                     # only failed tests re-run, passes kept
make reset-results                    # all tests re-run, ELFs and core configs kept
make clean CONFIG=<config> TAG=<tag>  # one pair: framework build + core config
make clean-all                        # every pair: framework builds + core configs + results
```

You can use these targets while the server and clients run. A target waits up to `RESET_TIMEOUT` seconds (default 60) for a running generation or claim, and then fails.

The report shows a generation error only while the status in `generation.json` is `failed`. A successful generation removes the old `generation.log`.

# Generation

The first time a `(config, tag)` pair is used, the server runs `scripts/gen_core.py` in the container with the settings from the client. The script writes `config/cores/atoomnetmarc/<config>/<tag>/` from the templates in `config/cores/template/`. Git ignores the generated directory.

A config name is the bare ISA string. It maps to a PlatformIO environment in `../RISC-V-emulator-Native/platformio_isa-extension-combination_env.ini`: `rv32imacb_zicsr_zifencei` maps to `RV32IMACBZicsr_Zifencei`. Settings per core, such as excluded ACT extensions, are `# act-` comment lines in that environment.

To remove the ACT build output (including the `work/` directory of the framework) and the generated core configs, run `scripts/act_container.sh make clean CONFIG=<config>`.

# AVR backend (simavr)

Tests can also run on an ATmega1284P simulated by [simavr](https://github.com/rv8-io/simavr). One firmware runs every config: `ATmega1284P_ACT` in `../RISC-V-emulator-AVR/platformio.ini`. It implements all ISA extensions that ACT tests. simavr gives it RAM in host memory and an exit register that stops the simulation and reports pass or fail.

Build the firmware and copy it to `hex/`:

```bash
pio run -e ATmega1284P_ACT -d ../RISC-V-emulator-AVR
cp ../RISC-V-emulator-AVR/.pio/build/ATmega1284P_ACT/firmware.hex ../RISC-V-emulator-AVR/hex/ATmega1284P_ACT.hex
```

The client reads the ini file of the AVR project. Only the ACT firmware environments in that file have `# isa:` and `# smoke` markers. Use a separate tag and `--halt-address 0x02000000`:

```bash
PYTHONPATH=client python -m actwork --server http://127.0.0.1:8000 \
  --ini ../RISC-V-emulator-AVR/platformio.ini \
  --smoke --tag avr \
  --load-base 0x80000000 --halt-address 0x02000000 \
  --run '../RISC-V-emulator-SimAVR/binaries/gcc/simavr-host -T 30 ../RISC-V-emulator-AVR/hex/ATmega1284P_ACT.hex {binary}'
```

Build the simavr wrapper in `../RISC-V-emulator-SimAVR` (environment `simavr-host`). It has no time limit unless you set one with `-T`.

To debug a failing test, use the disassembly firmware `ATmega1284P_ACT_DISASM`. It prints every instruction on the UART and is much slower. Build and copy it in the same way, point `--run` at it and raise `-T`.

# License

My code has the Apache 2.0 license. Individual files can have a different license; check the file itself.

[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](https://opensource.org/licenses/Apache-2.0)
