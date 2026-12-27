.PHONY: help lint-help

lint: lint-help

list_targets = awk ' \
	{ if (sub(/\\$$/, "")) { head = head $$0; next } $$0 = head $$0; head = "" } \
	/^ *((override|export) +)*define[ \t]/ { in_define = 1 } \
	/^ *endef/ { in_define = 0 } \
	in_define { next } \
	/^ *([^\#:=$$% \t]|\$$\([A-Za-z0-9_.-]+\))([^\#:=$$%]|\$$\([A-Za-z0-9_.-]+\))*::?([^:=]|$$)/ { \
	names = $$0; sub(/ *&?:.*/, "", names); \
	text = ""; if (match($$0, /[ \t]\#\#[ \t]+/)) text = substr($$0, RSTART + RLENGTH); \
	count = split(names, name, " "); \
	for (i = 1; i <= count; i++) if (name[i] !~ /^[._]/) print name[i] "\t" text \
	}' $(filter-out %.env,$(MAKEFILE_LIST))

help: ## ターゲットの一覧を出す
	@$(list_targets) | awk -F'\t' '$$2 != "" { printf "%-20s %s\n", $$1, $$2 }'
lint-help: ## 説明 (##) の無いターゲットが無いか検査
	@echo "==> Checking that every make target has a ## description" >&2
	@$(list_targets) | awk -F'\t' ' \
		!($$1 in text) { order[++count] = $$1 } \
		{ text[$$1] = text[$$1] $$2 } \
		END { \
			for (i = 1; i <= count; i++) if (text[order[i]] == "") { print "no ## description: " order[i]; failed = 1 } \
			exit failed \
		}' >&2
