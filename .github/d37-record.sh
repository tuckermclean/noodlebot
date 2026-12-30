#!/bin/sh
# D37 temporary recorder (never part of the final diff): d37-record.sh start|show
# A kprobe on unlink and rename of .gitignore and .containerignore in a folder named nb, noodlebot or d37probe stops the
# process (SIGSTOP), dumps its chain from /proc, and continues it.
set -u
log=/tmp/d37.log
case $1 in
start)
	command -v bpftrace >/dev/null || { sudo apt-get update -qq && sudo apt-get install -y -qq bpftrace; }
	cat > /tmp/d37.bt <<'BT'
kprobe:security_inode_unlink,
kprobe:security_inode_rename
{
	$d = (struct dentry *)arg1;
	$n = str($d->d_name.name);
	if ($n == ".gitignore" || $n == ".containerignore") {
		$p = str($d->d_parent->d_name.name);
		if ($p == "nb" || $p == "noodlebot" || $p == "d37probe") {
			signal("STOP");
			printf("HIT %d %s %s %s\n", pid, $n, $p, probe);
		}
	}
}
BT
	cat > /tmp/d37.py <<'PY'
import os, signal, sys, time

def rd(p):
    try:
        with open(p, "rb") as f:
            return f.read()
    except OSError:
        return b""

def link(p):
    try:
        return os.readlink(p)
    except OSError as e:
        return "?%s" % e.errno

for line in sys.stdin:
    print(line.rstrip(), flush=True)
    if not line.startswith("HIT "):
        continue
    first = pid = int(line.split()[1])
    print("D37 at %.3f" % time.time())
    while pid > 1:
        stat = rd("/proc/%d/stat" % pid)
        if not stat:
            print("D37  pid %d gone" % pid)
            break
        env = [e for e in rd("/proc/%d/environ" % pid).split(b"\0") if e.startswith((b"NBRT_", b"PWD="))]
        argv = rd("/proc/%d/cmdline" % pid).replace(b"\0", b" ")[:600]
        print("D37  pid %d cwd=%s argv=%r env=%r" % (pid, link("/proc/%d/cwd" % pid), argv, env))
        fd = rd("/proc/%d/fdinfo/255" % pid).split(b"\n")[0]
        if fd:
            print("D37    fd255 %s %r" % (link("/proc/%d/fd/255" % pid), fd))
        pid = int(stat.rsplit(b") ", 1)[1].split()[1])
    sys.stdout.flush()
    try:
        os.kill(first, signal.SIGCONT)
    except OSError:
        pass
PY
	sudo sh -c "nohup bpftrace --unsafe -B line /tmp/d37.bt 2>&1 | nohup python3 -I -u /tmp/d37.py >$log 2>&1 &"
	i=0
	until grep -q Attaching $log 2>/dev/null; do i=$((i + 1)); [ $i -lt 120 ] || break; sleep 1; done
	sleep 3
	# Self-check: the recorder must see this removal.
	mkdir -p /tmp/d37probe && (cd /tmp/d37probe && : >.gitignore && : >.containerignore && rm -f .gitignore .containerignore)
	sleep 2
	cat $log
	grep -q '^HIT .* d37probe' $log || { echo "d37-record: the self-check was not recorded" >&2; exit 1; }
	;;
show)
	echo "D37 record:"
	cat $log
	echo "D37 hits outside the self-check: $(grep '^HIT ' $log | grep -vc d37probe)"
	;;
esac
