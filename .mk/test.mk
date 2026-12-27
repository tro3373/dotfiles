.PHONY: test

test: ## shell と node のテストを並列に流し、落ちた物の出力だけを出す
	@echo "==> Running tests" >&2
	@$(mkfile_dir)/.mk/run-tests.sh
