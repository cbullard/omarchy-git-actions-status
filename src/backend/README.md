# GAS backend development

This directory contains the source for the compiled GAS backend. GAS users do
not need these development tools because supported Linux binaries are bundled
with the plugin.

## Requirements

- Go 1.23 or newer
- Linux when regenerating the bundled release artifacts

## Test and build locally

Run the backend tests from this directory:

```sh
go test ./...
```

Build a local binary without embedding machine-specific paths or VCS metadata:

```sh
CGO_ENABLED=0 go build -buildvcs=false -trimpath \
  -ldflags='-s -w -buildid=' -o /tmp/gas-backend .
```

The module uses only the Go standard library.

## Contributing backend changes

Pull requests are welcome. Keep changes focused and include tests for changed
behavior. From the repository root, regenerate the verified x86-64 and ARM64
archives whenever backend source or the build recipe changes:

```sh
scripts/build-backends
```

Then verify the checked-in artifacts and both launcher paths:

```sh
scripts/build-backends --check
scripts/test-backend-launcher
```

Do not replace files under `backends/` with ad hoc local builds. The build script
uses the release recipe, deterministic compression, and synchronized checksums.
