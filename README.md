# Settings_nodes

https://github.com/TeraStale/Settings_nodes.git


```bash
sudo bash -c 'bash <(curl -fsSL https://raw.githubusercontent.com/TeraStale/Settings_nodes/main/setup_server.sh)'
```

В Ubuntu security-обновления настраиваются через `unattended-upgrades` из официального
репозитория `https://security.ubuntu.com/ubuntu`, suite `${VERSION_CODENAME}-security`
(например, `noble-security`). Задача запускается еженедельно по понедельникам в 03:00;
источник APT переводится на HTTPS, если он указан как `http://security.ubuntu.com/ubuntu`.