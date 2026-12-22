# Populate a scratch checkout and HOME with the offline version 2 policy and its catalog pools.
s47_checkout() (
	set -e
	wt=$1 home=$2
	pd=$home/.config/noodlebot/profiles
	mkdir -p "$wt/scheduler" "$pd"
	cp "$src/../.gitignore" "$wt/"
	cp "$src/models.py" "$src/catalog.py" "$wt/scheduler/"
	cp "$src/testdata/router/valid.json" "$src/testdata/router/catalog.json" "$wt/"
	printf 'AUTH=api-key\nMETERED=1\n' >"$pd/meter"
	printf 'AUTH=oauth\nHARNESS=codex\n' >"$pd/cxfile"
	env -i PATH="$PATH" HOME="$home" GIT_CONFIG_NOSYSTEM=1 git init -q -b main "$wt"
)

s47_bytecode() {
	(cd "$1" && find . \( -name __pycache__ -o -name '*.pyc' \) -print)
}
