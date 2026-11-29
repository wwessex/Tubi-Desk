.PHONY: app release-zip verify-release-zip test icon

app:
	./scripts/make-app.sh

release-zip:
	./scripts/make-release-zip.sh

unexport ZIP
verify-release-zip: export TUBI_DESK_VERIFY_ZIP := $(value ZIP)
verify-release-zip:
	@test -n "$$TUBI_DESK_VERIFY_ZIP" || { printf '%s\n' 'Usage: make verify-release-zip ZIP=/path/to/Tubi-Desk.zip [CHECK_RESOURCES=1]' >&2; exit 2; }
	@python3 scripts/verify-release-zip.py $(if $(filter 1,$(CHECK_RESOURCES)),--check-resources) -- "$$TUBI_DESK_VERIFY_ZIP"

test:
	swift test

icon:
	./scripts/make-icon.sh
