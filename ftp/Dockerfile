FROM ubuntu:22.04
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      vsftpd iproute2 iputils-ping netcat-openbsd curl iperf3 ca-certificates \
 && rm -rf /var/lib/apt/lists/*
RUN mkdir -p /var/run/vsftpd/empty /srv/ftp \
 && useradd -d /srv/ftp -s /bin/bash ftpuser \
 && echo 'ftpuser:ftppass' | chpasswd
COPY vsftpd.conf /etc/vsftpd.conf
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh
EXPOSE 21 50000-50100
ENTRYPOINT ["/entrypoint.sh"]
