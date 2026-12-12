.PHONY: build run clean zip

build:
	./scripts/build.sh

run: build
	open build/MiniEQ.app

clean:
	rm -rf build

# The download for a GitHub release (Apple Silicon: the build is for this Mac).
zip: build
	ditto -c -k --keepParent build/MiniEQ.app build/MiniEQ.zip
