.PHONY: app release-zip test icon

app:
	./scripts/make-app.sh

release-zip:
	./scripts/make-release-zip.sh

test:
	swift test

icon:
	./scripts/make-icon.sh
