#!/bin/bash
# Session 3: sets up the server on its first start (Amazon Linux 2023).
# Log on the server: /var/log/gpa-setup.log
exec > /var/log/gpa-setup.log 2>&1
set -x

# Install Docker and Nginx. Try again if the network is not ready yet.
for i in 1 2 3 4 5; do
  dnf install -y docker nginx && break
  sleep 15
done

# Nginx receives visitors on port 80 and passes them to the app on port 8000.
cat > /etc/nginx/nginx.conf <<'CONF'
pid /run/nginx.pid;
events {}
http {
  server {
    listen 80;
    location / {
      proxy_pass http://127.0.0.1:8000;
      proxy_set_header Host $host;
    }
  }
}
CONF

systemctl enable --now docker
systemctl enable nginx
systemctl restart nginx

echo "SETUP FINISHED"
