uname -a && cat /etc/os-release | head -5
free -h && df -h / && nproc
ip a | grep -E "inet |inet6" | grep -v "127.0.0.1\|::1"
systemctl list-units --type=service --state=running \
  | grep -v "systemd\|dbus\|networkd\|resolved\|sshd\|cron\|ufw\|snap" | head -30


