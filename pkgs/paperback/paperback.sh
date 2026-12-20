#!/bin/sh
# Paperback treats any copy without an installer's uninstaller beside it as "portable", and a
# portable copy keeps its settings next to the program: /usr/lib/paperback, which users can't
# write to. Point it at the normal per-user folder instead (the same place an installed copy uses).
: "${PAPERBACK_CONFIG_DIR:=${XDG_CONFIG_HOME:-$HOME/.config}/Paperback}"
export PAPERBACK_CONFIG_DIR
exec /usr/lib/paperback/paperback "$@"
