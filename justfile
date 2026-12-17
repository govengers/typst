set shell := ["bash", "-euo", "pipefail", "-c"]

# govengers/typst, from the library template of govengers/standards (templates/library).
# A library pins its tools here with go run, not with tool directives in go.mod (TCH-002).

gotestsum := "go run gotest.tools/gotestsum@v1.13.0"
govulncheck := "go run golang.org/x/vuln/cmd/govulncheck@v1.9.0"
coverage_threshold := "80"
coverage_excluded := "/examples/|/test/"
e2e_inputs := "test/e2e"

# The typst release the end-to-end suite runs against, with the SHA-256 of each release archive
typst_version := "0.15.1"
typst_binary := justfile_directory() / "sandbox/typst" / typst_version / "typst"

# The veraPDF release that checks the PDF/A output of the end-to-end suite, run on a pinned Temurin JRE
verapdf_version := "1.30.4"
verapdf_sha256 := "04415ef3f149526a3048b9889723e81320ddf013bd891bcc7f0f297f3eadcc23"
jre_release := "21.0.13.1_2"
verapdf_binary := justfile_directory() / "sandbox/verapdf" / verapdf_version / "verapdf"

default:
    @just --list

# Vet and lint with the govengers baseline (.golangci.yml, copied from govengers/standards, LIB-005 checks enabled)
lint:
    go vet ./...
    go vet -tags e2e ./test/e2e/...
    golangci-lint run ./...

# Unit tests of changed and affected packages; the Go test cache replays the rest (TST-014). Fails below the coverage threshold (TST-010)
test *flags:
    mkdir -p sandbox
    {{gotestsum}} --format testname --jsonfile sandbox/unit.json -- -race -coverprofile=sandbox/unit.raw.cover {{flags}} ./...
    grep -v -E '{{coverage_excluded}}' sandbox/unit.raw.cover > sandbox/unit.cover
    go tool cover -func=sandbox/unit.cover > sandbox/unit.func
    awk -v threshold={{coverage_threshold}} '/^total:/ { found = 1; sub("%", "", $3); print "coverage " $3 "%"; if ($3 + 0 < threshold) { print "coverage is below " threshold "%"; exit 1 } } END { if (!found) { print "no coverage total"; exit 1 } }' sandbox/unit.func

# Every unit test, uncached and shuffled: the nightly run and before a release (TST-014, TST-005)
test-all: (test "-count=1" "-shuffle=on")

# Install the pinned typst release into sandbox/typst for the end-to-end suite, checksum verified
install-typst:
    #!/usr/bin/env bash
    set -euo pipefail
    target="{{typst_binary}}"
    if [ -x "$target" ]; then exit 0; fi
    case "$(uname -s)-$(uname -m)" in
        Linux-x86_64) asset=typst-x86_64-unknown-linux-musl; sha256=a6d077d0a95eed5a2eba715b2dae06be954f624ccbf85758a03f389ded33118c ;;
        Linux-aarch64 | Linux-arm64) asset=typst-aarch64-unknown-linux-musl; sha256=5aa8d74a3d906e60ea12a66ac2f37f8eef1b14cbad7182a745e393a10c23dcee ;;
        Darwin-arm64) asset=typst-aarch64-apple-darwin; sha256=48f62ed034aa3a7978309579ac6ca00045e2ef0da73114e8af27cfd8e74dc05a ;;
        Darwin-x86_64) asset=typst-x86_64-apple-darwin; sha256=7f9fdd9584866245de9a79e0add8f9236fae6f40a8a45e2c4771ccc14db4e0fa ;;
        *) echo "no typst {{typst_version}} release for $(uname -s)-$(uname -m)"; exit 1 ;;
    esac
    download=$(mktemp -d)
    trap 'rm -rf "$download"' EXIT
    curl -fsSL --retry 3 -o "$download/typst.tar.xz" "https://github.com/typst/typst/releases/download/v{{typst_version}}/$asset.tar.xz"
    echo "$sha256  $download/typst.tar.xz" | shasum -a 256 -c - > /dev/null
    tar -xJf "$download/typst.tar.xz" -C "$download"
    mkdir -p "$(dirname "$target")"
    mv "$download/$asset/typst" "$target"
    "$target" --version

# Install the pinned veraPDF and the JRE it runs on into sandbox/verapdf for the end-to-end suite, checksums verified
install-verapdf:
    #!/usr/bin/env bash
    set -euo pipefail
    target="{{verapdf_binary}}"
    if [ -x "$target" ]; then exit 0; fi
    case "$(uname -s)-$(uname -m)" in
        Linux-x86_64) jre=x64_linux; jre_sha256=18f44fab9065217f3ba61d0eef8a7b5f3c3713aa7293001b0d4ac10ede3850f0 ;;
        Linux-aarch64 | Linux-arm64) jre=aarch64_linux; jre_sha256=52bc58323d9266538a6361a3cf8365fc1186dd9510d7f33f623681c4aabb7e72 ;;
        Darwin-arm64) jre=aarch64_mac; jre_sha256=848feb1906c7de79de4f8391636042193fbd46eff86e26299506c4656f62c260 ;;
        Darwin-x86_64) jre=x64_mac; jre_sha256=10cee6ba4cd83fd4613a3f0bb3ef9dddd68c68d5f3ccfcc7e456707c9e1eafe0 ;;
        *) echo "no Temurin JRE for $(uname -s)-$(uname -m)"; exit 1 ;;
    esac
    release="{{jre_release}}"
    download=$(mktemp -d)
    trap 'rm -rf "$download"' EXIT
    curl -fsSL --retry 3 -o "$download/jre.tar.gz" "https://github.com/adoptium/temurin21-binaries/releases/download/jdk-${release/_/%2B}/OpenJDK21U-jre_${jre}_hotspot_${release}.tar.gz"
    echo "$jre_sha256  $download/jre.tar.gz" | shasum -a 256 -c - > /dev/null
    curl -fsSL --retry 3 -o "$download/verapdf.zip" "https://software.verapdf.org/releases/1.30/verapdf-greenfield-{{verapdf_version}}-installer.zip"
    echo "{{verapdf_sha256}}  $download/verapdf.zip" | shasum -a 256 -c - > /dev/null
    directory="$(dirname "$target")"
    mkdir -p "$directory/jre"
    tar -xzf "$download/jre.tar.gz" -C "$directory/jre" --strip-components 1
    java_home="$directory/jre"
    if [ -d "$java_home/Contents/Home" ]; then java_home="$java_home/Contents/Home"; fi
    unzip -q "$download/verapdf.zip" -d "$download"
    # The installer runs headless from an IzPack auto-install file: the command-line packs only.
    cat > "$download/install.xml" <<EOF
    <AutomatedInstallation langpack="eng">
      <com.izforge.izpack.panels.htmlhello.HTMLHelloPanel id="welcome"/>
      <com.izforge.izpack.panels.target.TargetPanel id="install_dir"><installpath>$directory/install</installpath></com.izforge.izpack.panels.target.TargetPanel>
      <com.izforge.izpack.panels.packs.PacksPanel id="sdk_pack_select">
        <pack index="0" name="veraPDF GUI" selected="true"/>
        <pack index="1" name="veraPDF Batch files" selected="true"/>
        <pack index="2" name="veraPDF Validation model" selected="false"/>
        <pack index="3" name="veraPDF Documentation" selected="false"/>
        <pack index="4" name="veraPDF Sample Plugins" selected="false"/>
      </com.izforge.izpack.panels.packs.PacksPanel>
      <com.izforge.izpack.panels.install.InstallPanel id="install"/>
      <com.izforge.izpack.panels.finish.FinishPanel id="finish"/>
    </AutomatedInstallation>
    EOF
    "$java_home/bin/java" -jar "$download/verapdf-greenfield-{{verapdf_version}}/verapdf-izpack-installer-{{verapdf_version}}.jar" "$download/install.xml" > /dev/null
    printf '#!/usr/bin/env bash\nJAVA_HOME="%s" exec "%s" "$@"\n' "$java_home" "$directory/install/verapdf" > "$target"
    chmod +x "$target"
    "$target" --version

# Reproducible compiled suite: its hash says whether the suite has anything new to test (TST-015)
e2e-build:
    mkdir -p sandbox/e2e-build
    go test -c -race -tags e2e -trimpath -buildvcs=false -o sandbox/e2e-build/ ./test/e2e/...

# The end-to-end suite against the real typst release, always (TST-011)
test-e2e-all: install-typst install-verapdf e2e-build
    mkdir -p sandbox
    TYPST_BINARY="{{typst_binary}}" VERAPDF_BINARY="{{verapdf_binary}}" {{gotestsum}} --format testname --jsonfile sandbox/e2e.json -- -race -tags e2e -trimpath -buildvcs=false -count=1 ./test/e2e/...

# The end-to-end suite, skipped when suite, inputs, typst and veraPDF releases equal a green run (TST-015); keeps sandbox/e2e.json for CI badges
test-e2e: e2e-build
    #!/usr/bin/env bash
    set -euo pipefail
    key=$( (find sandbox/e2e-build {{e2e_inputs}} -type f -print0 | sort -z | xargs -0 shasum -a 256; echo "typst {{typst_version}} verapdf {{verapdf_version}} jre {{jre_release}}") | shasum -a 256 | cut -c1-32)
    passed="sandbox/e2e-passed/$key"
    if [ -f "$passed/e2e.json" ]; then
        echo "e2e skipped: suite and inputs equal the green run $key"
        cp "$passed/e2e.json" sandbox/e2e.json
        exit 0
    fi
    "{{just_executable()}}" test-e2e-all
    mkdir -p "$passed"
    cp sandbox/e2e.json "$passed/e2e.json"

# Scan for known vulnerabilities in reachable code (TCH-008)
vulncheck:
    {{govulncheck}} ./...

# Everything CI runs on a change
check: lint test test-e2e vulncheck
