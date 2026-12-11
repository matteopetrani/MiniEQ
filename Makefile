.PHONY: build run clean

build:
	./scripts/build.sh

run: build
	open build/MiniEQ.app

clean:
	rm -rf build
