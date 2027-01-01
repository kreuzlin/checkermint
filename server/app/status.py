#!/usr/bin/python3 -IB
"""The state of the site as one line of JSON; `<name> status` prints it.

commit, pinned (the build a rollback fixed, or null), deploying and restore_testing (true while one
runs), failed (images an automatic deploy took back, and when), containers, tree (which state of the
folder server/ of the repository is installed: the id Git gives the folder), tree_failed (the state
whose installation stopped), backups (newest first, time and size only). No secrets and no personal data.
"""

import fcntl
import glob
import json
import os
import subprocess

LIB = os.path.dirname(os.path.abspath(__file__))
NAME = os.path.basename(LIB)
STATE = f"/var/lib/{NAME}"


def read(name):
    try:
        with open(name, encoding="utf-8") as file:
            return file.read().strip() or None
    except OSError:
        return None


def locked(name):
    try:
        with open(f"{STATE}/{name}", "a", encoding="utf-8") as file:
            fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return False
    except BlockingIOError:
        return True


def containers():
    form = (
        '{{.Label "com.docker.compose.service"}}\t{{.State}}\t{{.Status}}\t{{.Image}}'
    )
    done = subprocess.run(
        [
            "/usr/bin/docker",
            "ps",
            "-a",
            "--filter",
            f"label=com.docker.compose.project={NAME}",
            "--format",
            form,
        ],
        capture_output=True,
        text=True,
        timeout=30,
        check=True,
    )
    rows = [line.split("\t") for line in done.stdout.splitlines()]
    return {
        service: {"state": state, "status": status, "image": image}
        for service, state, status, image in rows
    }


def commit():
    done = subprocess.run(
        ["/usr/bin/docker", "exec", f"{NAME}-web-1", "printenv", "APP_COMMIT"],
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    return done.stdout.strip() or None


def backups():
    found = [os.stat(path) for path in glob.glob(f"{STATE}/backups/db-*.dump")]
    return [
        {"time": int(s.st_mtime), "size": s.st_size}
        for s in sorted(found, key=lambda s: s.st_mtime, reverse=True)
    ]


def main():
    failed = read(f"{STATE}/deploy-failed")
    print(
        json.dumps(
            {
                "commit": commit(),
                "pinned": read(f"{STATE}/pin"),
                "deploying": locked("deploy.lock"),
                "restore_testing": locked("restore-test.lock"),
                "failed": {
                    "at": int(os.stat(f"{STATE}/deploy-failed").st_mtime),
                    "images": failed.splitlines(),
                }
                if failed
                else None,
                "containers": containers(),
                "tree": read(f"{LIB}/tree"),
                "tree_failed": read(f"{LIB}/tree-failed"),
                "backups": backups(),
            }
        )
    )


if __name__ == "__main__":
    main()
