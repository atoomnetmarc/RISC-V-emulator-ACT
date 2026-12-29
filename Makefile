# Makefile
# Wrapper that bridges the ACT4 framework clone (in ./work/src/riscv-arch-test)
# with the config in this repository.

# ACT4 framework clone (gitignored under ./work/src/). The pinned commit lives in
# ../RISC-V-emulator-Tools-Container/Dockerfile (ARG ACT_COMMIT); the container's
# ENV ACT_DIR=/opt/riscv-arch-test overrides this path.
ACT_DIR ?= $(CURDIR)/work/src/riscv-arch-test

# Compiler tag. Namespaces the generated config, the ELFs, and the results
# under one (config, tag) pair. The work server passes the client's tag.
TAG ?= gcc

# Generation settings JSON (load_base, halt_address). The work server writes
# the posted settings to this file before invoking gen_core.py.
SETTINGS ?= $(CURDIR)/work/settings.json

# Config directory layout in this repository: <CONFIG>/<TAG>.
CONFIG_DIR := config/cores/atoomnetmarc/$(CONFIG)/$(TAG)

# Targets that do not need a core configuration.
ifeq ($(filter clean clean-all reset-results reset-failed,$(MAKECMDGOALS)),)

# Core configurations are generated on demand from the bare ISA string
# (e.g. CONFIG=rv32imacb_zicsr_zifencei). The generator maps the name to a
# PlatformIO environment in ../RISC-V-emulator-Native and writes the config
# directory. Existing directories are left untouched.
ifeq ($(wildcard $(CONFIG_DIR)/config.mk),)
$(shell python3 scripts/gen_core.py $(CONFIG) --tag $(TAG) --settings $(SETTINGS) >/dev/null)
endif

# Per-core settings (EMULATOR_ENV, EXCLUDE_EXTENSIONS) live in the config
# directory itself, so adding a core needs no Makefile changes. Command-line
# overrides still win over the values set here.
include $(CONFIG_DIR)/config.mk

endif

# Absolute path to the config file, passed into the external framework.
CONFIG_FILE := $(abspath $(CONFIG_DIR)/test_config.yaml)

# Sail reference model binary; container overrides to /opt/sail-riscv/build/c_emulator.
SAIL_BIN ?= $(CURDIR)/work/src/sail-riscv/build/c_emulator

# Parallel jobs for run_tests.py. Each emulator process allocates 16 MiB of
# RAM, so keep this modest to avoid exhausting memory on large test suites.
JOBS ?= $(shell nproc)

# Seconds a reset waits for a running generation or client before it fails.
RESET_TIMEOUT ?= 60

.PHONY: elfs clean clean-all reset-results reset-failed

# The framework builds into $(WORKDIR)/<udb yaml stem>/elfs; gen_core.py names
# the udb yaml after the tag, so WORKDIR=work/<CONFIG> lands the elfs in the
# pair layout work/<CONFIG>/<TAG>/elfs that the work server serves from.
# STAMP_DIR is outside work/, because the stamps must have the same lifetime as
# the generated tests, which are in the container and not on the host.
elfs:
	@cd "$(ACT_DIR)" && PATH="$(SAIL_BIN):$$PATH" make -j"$(JOBS)" elfs WORKDIR="$(ACT_DIR)/work/$(CONFIG)" STAMP_DIR="$(ACT_DIR)/stamps/$(CONFIG)" CONFIG_FILES="$(CONFIG_FILE)" $(if $(EXCLUDE_EXTENSIONS),EXCLUDE_EXTENSIONS="$(EXCLUDE_EXTENSIONS)",)

clean:
	@if [ -d "$(ACT_DIR)" ]; then cd "$(ACT_DIR)" && make clean || true; fi
	@python3 scripts/reset.py clean --config "$(CONFIG)" --tag "$(TAG)" --timeout "$(RESET_TIMEOUT)" --act-dir "$(ACT_DIR)"

# Stored results live in work/<CONFIG>/<TAG>/ next to the built ELFs. Removing
# the state makes the server re-register every ELF as pending, so a rerun
# skips generation and the ELF build. The reset takes the same per-config and
# per-pair locks as the server, so it also works while the server runs.
reset-results:
	@python3 scripts/reset.py results --timeout "$(RESET_TIMEOUT)"

# Reset only the failed tests; passes are kept and not re-executed.
reset-failed:
	@python3 scripts/reset.py failed --timeout "$(RESET_TIMEOUT)"

# Full reset of every (config, tag) pair: framework build, generated core
# configs, and stored results. Recurses into clean for each pair found under
# config/cores/atoomnetmarc/.
clean-all: reset-results
	@for cfg in config/cores/atoomnetmarc/*/; do \
		[ -e "$$cfg" ] || continue; \
		config=$$(basename "$$cfg"); \
		for tagdir in "$$cfg"*/; do \
			[ -e "$$tagdir" ] || continue; \
			$(MAKE) clean CONFIG=$$config TAG=$$(basename "$$tagdir") --no-print-directory; \
		done; \
	done
	@rm -rf config/cores/atoomnetmarc/*
