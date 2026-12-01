#!/bin/bash
# Must run BEFORE 'docker compose down', otherwise the docker_ran network cannot be removed.
sudo docker rm -f ftp_server 2>&1 | head -1
