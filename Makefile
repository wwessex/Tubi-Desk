.PHONY: app test icon

app:
	./scripts/make-app.sh

test:
	swift test

icon:
	./scripts/make-icon.sh
