#!/usr/bin/env bash
set -e # Exit if one of commands exit with non-zero exit code
set -u # Treat unset variables and parameters other than the special parameters ‘@’ or ‘*’ as an error
set -o pipefail # Any command failed in the pipe fails the whole pipe

if ! /bin/test -z "${AEROSPACE_VERBOSE_BUILD:-}"; then
    # Microseconds are taken as the last 6 chars of EPOCHREALTIME because its decimal separator is locale-dependent
    PS4='+ \D{%H:%M:%S}.${EPOCHREALTIME: -6} '
    set -x # Print shell commands as they are executed (or you can try -v which is less verbose)
fi

if ! grep -q '^5\.' <<< "$BASH_VERSION"; then
    echo "Your bash version is too old. Version 5 is the minimum required version" > /dev/stderr
    echo "Either activate mise in your shell, or run the script through mise: mise exec -- $0" > /dev/stderr
    exit 1
fi

add-optional-dep-to-bin() {
    if /usr/bin/which "$1" &> /dev/null; then
        file=".deps/bin/${2:-$1}"
        > "$file" /bin/echo "#!/bin/bash"
        >> "$file" /bin/echo "exec '$(/usr/bin/which "$1")' \"\$@\""
    fi
}

add-mise-tool-to-bin() {
    tool=$1
    path_inside_tool=$2
    file=".deps/bin/$(basename "$path_inside_tool")"
    # No error if the tool isn't installed, because not all of the scripts need all of the tools
    if tool_root="$("$mise" where "$tool" 2> /dev/null)"; then
        > "$file" /bin/echo "#!/bin/bash"
        # SwiftPM passes -color-diagnostics to swift-frontend even when the output is not a TTY.
        # Without the explicit opt-out, piped output (e.g. \`./build-debug.sh | tee\`) contains escape sequences
        # This is a Swift 6.4 bug. I am just too lazy to report it.
        # I expect that this bug will be fixed in some time without my report anyway
        if test "$tool" = swift; then >> "$file" /bin/echo "export NO_COLOR=1"; fi
        >> "$file" /bin/echo "exec '$tool_root/$path_inside_tool' \"\$@\""
    fi
}

add-mise-tools-to-bin() {
    if ! mise="$(/usr/bin/which mise)"; then
        echo "ERROR: mise is not installed. See dev-docs/development.md" > /dev/stderr
        exit 1
    fi
    if ! "$mise" where swift &> /dev/null; then
        echo "ERROR: Build dependencies are not installed. Run: mise trust && mise install" > /dev/stderr
        exit 1
    fi
    add-mise-tool-to-bin swift usr/bin/swift
    add-mise-tool-to-bin swiftlint swiftlint
    add-mise-tool-to-bin swiftformat swiftformat
    add-mise-tool-to-bin xcodegen xcodegen
    add-mise-tool-to-bin github:nikitabobko/periphery periphery
    AEROSPACE_SWIFT_TOOLCHAIN="$("$mise" where swift)"
    export AEROSPACE_SWIFT_TOOLCHAIN
}

warn-if-no-xcode() {
    developer_dir="${DEVELOPER_DIR:-$(/usr/bin/xcode-select -p)}"
    if ! /bin/test -d "$developer_dir/Platforms/MacOSX.platform"; then
        {
            echo "WARNING: '$developer_dir' is not an Xcode installation (Command Line Tools?)"
            echo "WARNING: The build will likely fail (e.g. SwiftUI macros like @State can't be expanded)"
            echo "WARNING: Fix: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
        } > /dev/stderr
    fi
}

if /bin/test -z "${NUKE_PATH:-}"; then
    warn-if-no-xcode
    /bin/rm -rf .deps/bin
    /bin/mkdir -p .deps/bin

    add-optional-dep-to-bin bash
    add-optional-dep-to-bin fish # build-shell-completion.sh
    add-optional-dep-to-bin rustc # build-shell-completion.sh
    add-optional-dep-to-bin cargo # build-shell-completion.sh
    add-optional-dep-to-bin brew # install-from-sources.sh
    add-optional-dep-to-bin bundle # build-docs.sh
    add-optional-dep-to-bin bundler # build-docs.sh
    add-optional-dep-to-bin gpg # script/publish-site.sh (Authentication via gpg)
    add-optional-dep-to-bin git
    add-mise-tools-to-bin

    export PATH="${PWD}/.deps/bin:/bin:/usr/bin"
    chmod +x .deps/bin/*
    export NUKE_PATH=1
fi
