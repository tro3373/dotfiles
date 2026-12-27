SHELL := bash
.SHELLFLAGS := -eu -o pipefail -c # -c: Needed in .SHELLFLAGS. Default is -c.
.DEFAULT_GOAL := all
mkfile_dir := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))

.NOTPARALLEL:
.PHONY: all lint

all: lint test ## lint と test をすべて流す
lint: ## 静的検査をすべて流す

include $(mkfile_dir)/.mk/*.mk
