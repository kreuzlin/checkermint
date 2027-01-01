#!/usr/bin/python3 -IB
"""The state of Forgejo as one line of JSON; `checkermint-git status` prints it.

image, state and status of the container, restore_testing (true while a restore test runs), kept
(volumes with the data of a version that failed) and backups (newest first, time and size only).
No secrets and no personal data.
"""

import fcntl
import glob
import json
import os
import subprocess

STATE = "/var/lib/checkermint-git"


def docker(*arguments):
    done = subprocess.run(
        ["/usr/bin/docker", *arguments],
        capture_output=True,
        text=True,
        timeout=30,
        check=True,
    )
    return done.stdout.splitlines()


def testing():
    try:
        with open(f"{STATE}/restore-test.lock", "a", encoding="utf-8") as file:
            fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return False
    except BlockingIOError:
        return True


def main():
    form = "{{.Image}}\t{{.State}}\t{{.Status}}"
    rows = docker(
        "ps",
        "-a",
        "--filter",
        "label=com.docker.compose.project=checkermint-git",
        "--format",
        form,
    )
    image, state, status = rows[0].split("\t") if rows else (None, "missing", "")
    files = [os.stat(path) for path in glob.glob(f"{STATE}/backups/forgejo-*.tar.gz")]
    print(
        json.dumps(
            {
                "image": image,
                "state": state,
                "status": status,
                "restore_testing": testing(),
                "kept": docker(
                    "volume", "ls", "-q", "--filter", "name=forgejo_data_failed"
                ),
                "backups": [
                    {"time": int(s.st_mtime), "size": s.st_size}
                    for s in sorted(files, key=lambda s: s.st_mtime, reverse=True)
                ],
            }
        )
    )


if __name__ == "__main__":
    main()
