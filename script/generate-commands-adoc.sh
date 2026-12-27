#!/usr/bin/env bash
cd "$(dirname "$0")/.."
source ./script/setup.sh

commands() {
    for file in docs/aerospace-*.adoc; do
        subcommand="${file#docs/aerospace-}"
        echo "${subcommand%.adoc}"
    done | LC_ALL=C sort | while read -r subcommand; do
        cat <<EOF

== $subcommand
----
include::aerospace-$subcommand.adoc[tags=synopsis]
----
include::aerospace-$subcommand.adoc[tags=purpose]
include::aerospace-$subcommand.adoc[tags=body]
EOF
    done
}

# It's cheap, no need for incrementality
cat <<EOF > ./docs/commands.adoc
// FILE IS GENERATED FROM docs/aerospace-*.adoc files
// TO REGENERATE THE FILE RUN generate.sh
= AeroSpacer Commands
include::util/site-attributes.adoc[]

include::util/header.adoc[]

Commands documentation is also available as manpages.

Flags that take a value can be specified either as \`--flag value\` or as \`--flag=value\`.
For example, \`list-workspaces --monitor focused --empty=no\` is the same as \`list-workspaces --monitor focused --empty no\`.
$(commands)
EOF
