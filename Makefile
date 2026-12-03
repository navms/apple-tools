.PHONY: build release test clean install doctor register

build:
	swift build

release:
	./scripts/build.sh

test:
	swift test

install: release
	./scripts/install.sh

register: release
	./scripts/register-app.sh

doctor: release
	./dist/apple-tools doctor

clean:
	swift package clean
	rm -rf dist
