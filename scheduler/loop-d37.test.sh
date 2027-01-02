#!/bin/sh
# D37-AC-2: xtrace-fuzz2 shows fb_stop reaching rm with an empty prefix.
set -eu
loop=$(cd "$(dirname "$0")" && pwd)/loop.sh
d=$(mktemp -d) && [ -d "$d" ] || exit 1
trap 'rm -rf "$d"' EXIT
cd "$d" || exit 1
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
git init -q --separate-git-dir="$PWD/meta" fixture
cd fixture || exit 1
[ "$(git rev-parse --show-toplevel)" = "$PWD" ] && [ -f .git ] || exit 1
touch .gitignore .containerignore
git add -f .gitignore .containerignore
git ls-files --error-unmatch .gitignore .containerignore >/dev/null

cat > record.bash <<'BASH'
PATH=/nonexistent
pgrep() { :; }
wait() { :; }
kill() {
    for target in "$@"; do
        [[ $target == "$expected_pid" && -n $expected_pid ]] || echo "unexpected signal target $target"
    done
}
rm() {
    for file in "$@"; do
        case "$file" in
            -f|--|/dev/null/*) continue ;;
            "$owned".*) [[ -n $owned ]] || echo "unsafe $file" ;;
            *) echo "unsafe $file" ;;
        esac
        [[ $file != "$owned.tmp" ]] || echo selected
    done
}
BASH

failed=0
for stop in fb_stop prio_stop hk_stop; do
    case $stop in
        fb_stop) var=fb prefix=feedback-run ;;
        prio_stop) var=psync prefix=priority-sync ;;
        hk_stop) var=hk prefix=housekeeping-run ;;
    esac
    sed -n "/^$stop() {/,/^}/p" "$loop" > function.bash
    for mode in empty unset normal; do
        label="D37-AC-2 $stop $mode"
        pid='' owned='' expected=''
        if [ "$mode" = normal ]; then
            pid=12345
            owned="$PWD/$prefix.$$.1"
            touch "$owned.tmp"
            expected=selected
            cp function.bash subject.bash
        else
            # Model Bash skipping just the initial short-circuit return.
            sed '2s/ || return 0$//' function.bash > subject.bash
        fi
        if output=$(bash --noprofile --norc -c '
            source record.bash
            source subject.bash || exit 1
            expected_pid=$3 owned=$4
            printf -v "${2}_pid" %s "$3"
            if [[ $5 == unset ]]; then
                unset "${2}_pre"
            else
                printf -v "${2}_pre" %s "$4"
            fi
            "$1"
        ' fixture "$stop" "$var" "$pid" "$owned" "$mode" 2>&1) && [ "$output" = "$expected" ]; then
            echo "PASS: $label"
        else
            echo "FAIL: $label $(echo "$output" | tr '\n' ' ')"
            failed=1
        fi
    done
done
exit "$failed"
