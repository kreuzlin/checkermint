# A throwaway server like the real one, with systemd and its own Docker.
FROM ubuntu:26.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    systemd systemd-sysv dbus openssh-server sudo sudo-rs cron git curl ca-certificates python3 iproute2 \
    docker.io docker-compose-v2 polkitd rsyslog bsdutils && rm -rf /var/lib/apt/lists/*
RUN sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
