.PHONY: lint-sh

lint: lint-sh

lint-sh: ## shell script を shellcheck で検査
	@echo "==> Running shellcheck" >&2
	@$(mkfile_dir)/.mk/lint-sh.sh
