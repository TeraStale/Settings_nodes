#!/bin/bash
#sudo chmod +x ./setup_server.sh
#sudo ./setup_server.sh <SSH_PUB_KEY> [SSH_PORT] 
# Скрипт для автоматической настройки сервера защиты на Ubuntu
# Запускать с sudo: sudo ./setup_server.sh
# Параметры: публичный ключ SSH, порт SSH (по умолчанию 10022)

set -e  # Остановить при ошибке

# Параметры
SSH_KEY="$1"
SSH_PORT="${2:-10022}"
SYSTEM="${3:-}"

# Выбор целевой системы
prompt_system() {
    echo "Выберите систему, под которую будет использоваться скрипт:"
    echo "1) Ubuntu/Debian"
    echo "2) RHEL/CentOS/Fedora"
    echo "3) Arch Linux"
    echo "4) Автоопределение"
    read -r SYSTEM_CHOICE

    case "${SYSTEM_CHOICE:-4}" in
        1) SYSTEM="debian" ;;
        2) SYSTEM="rhel" ;;
        3) SYSTEM="arch" ;;
        *)
            if [ -f /etc/os-release ]; then
                . /etc/os-release
                case "${ID:-}" in
                    ubuntu|debian) SYSTEM="debian" ;;
                    centos|rhel|rocky|almalinux|fedora) SYSTEM="rhel" ;;
                    arch|manjaro) SYSTEM="arch" ;;
                    *) SYSTEM="debian" ;;
                esac
            else
                SYSTEM="debian"
            fi
            ;;
    esac
}

if [ -z "$SYSTEM" ]; then
    prompt_system
fi

case "$SYSTEM" in
    debian) PKG_MANAGER="apt-get" ;;
    rhel) PKG_MANAGER="dnf" ;;
    arch) PKG_MANAGER="pacman" ;;
    *) SYSTEM="debian" ; PKG_MANAGER="apt-get" ;;
esac

show_system_details() {
    local os_name="unknown"
    local os_version="unknown"
    local os_codename="unknown"
    local kernel
    local architecture
    local hostname_value
    local init_system
    local network_interface
    local ip_addresses
    local bbr_available

    if [ -f /etc/os-release ]; then
        . /etc/os-release
        os_name="${PRETTY_NAME:-${NAME:-unknown}}"
        os_version="${VERSION_ID:-unknown}"
        os_codename="${VERSION_CODENAME:-${UBUNTU_CODENAME:-unknown}}"
    fi

    kernel=$(uname -r 2>/dev/null || echo "unknown")
    architecture=$(uname -m 2>/dev/null || echo "unknown")
    hostname_value=$(hostname 2>/dev/null || echo "unknown")
    init_system=$(ps -p 1 -o comm= 2>/dev/null || echo "unknown")
    network_interface=$(ip route 2>/dev/null | awk '/default/ {print $5; exit}')
    network_interface="${network_interface:-unknown}"
    ip_addresses=$(ip -brief address show 2>/dev/null | sed 's/[[:space:]]\+/ /g' || echo "unavailable")
    bbr_available=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || echo "unknown")

    echo
    echo "========== Сведения о системе =========="
    echo "Дистрибутив:        $os_name"
    echo "Версия:             $os_version"
    echo "Кодовое имя:        $os_codename"
    echo "Тип скрипта:        $SYSTEM"
    echo "Пакетный менеджер:  $PKG_MANAGER"
    echo "Ядро:               $kernel"
    echo "Архитектура:        $architecture"
    echo "Имя хоста:          $hostname_value"
    echo "Система init:       $init_system"
    echo "Интерфейс сети:     $network_interface"
    echo "BBR доступен:       $bbr_available"
    echo "SSH-порт настройки:  $SSH_PORT"
    echo "IP-адреса:"
    printf '%s\n' "$ip_addresses"
    echo "========================================="
    echo
}

install_pkg() {
    case "$SYSTEM" in
        debian)
            apt-get install -y "$@"
            ;;
        rhel)
            if command -v dnf >/dev/null 2>&1; then
                dnf install -y "$@"
            else
                yum install -y "$@"
            fi
            ;;
        arch)
            pacman -S --noconfirm "$@"
            ;;
        *)
            apt-get install -y "$@"
            ;;
    esac
}

echo "Начало настройки сервера..."

echo "Выбрана система: $SYSTEM"
show_system_details

prepare_debian_repositories() {
    if [ "$SYSTEM" != "debian" ] || [ ! -f /etc/os-release ]; then
        return 0
    fi

    . /etc/os-release
    if [ "${VERSION_CODENAME:-}" != "buster" ]; then
        return 0
    fi

    echo "Обнаружен Debian 10 Buster: переключаю APT на архивные репозитории..."
    if [ ! -f /etc/apt/sources.list.before-buster-archive ]; then
        cp /etc/apt/sources.list /etc/apt/sources.list.before-buster-archive
    fi

    find /etc/apt -type f -name '*.list' -print0 | while IFS= read -r -d '' source_file; do
        sed -i \
            -e 's|http://deb.debian.org/debian|http://archive.debian.org/debian|g' \
            -e 's|https://deb.debian.org/debian|http://archive.debian.org/debian|g' \
            -e 's|http://security.debian.org/debian-security|http://archive.debian.org/debian-security|g' \
            -e 's|https://security.debian.org/debian-security|http://archive.debian.org/debian-security|g' \
            "$source_file"
    done

    cat > /etc/apt/apt.conf.d/99-buster-archive <<'EOF'
Acquire::Check-Valid-Until "false";
Acquire::AllowInsecureRepositories "true";
EOF
}

# Функция для обновления системы
update_system() {
    echo "Обновление системы..."
    case "$SYSTEM" in
        debian)
            prepare_debian_repositories
            apt-get update && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y
            ;;
        rhel)
            if command -v dnf >/dev/null 2>&1; then
                dnf upgrade -y
            else
                yum update -y
            fi
            ;;
        arch)
            pacman -Syu --noconfirm
            ;;
    esac
    install_pkg ufw
}

setup_security_cron() {
    echo "Настройка cron для обновлений безопасности..."

    if ! command -v crontab >/dev/null 2>&1; then
        case "$SYSTEM" in
            debian)
                install_pkg cron
                ;;
            rhel)
                install_pkg cronie
                ;;
            arch)
                install_pkg cronie
                ;;
        esac
    fi

    case "$SYSTEM" in
        debian)
            install_pkg unattended-upgrades
            cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::Download-Upgradeable-Packages "1";
APT::Periodic::AutocleanInterval "7";
EOF

            cat > /etc/apt/apt.conf.d/50unattended-upgrades <<'EOF'
Unattended-Upgrade::Allowed-Origins {
    "${distro_id}:${distro_codename}";
    "${distro_id}:${distro_codename}-security";
    "${distro_id}ESM:${distro_codename}";
};

Unattended-Upgrade::Package-Blacklist {
};

Unattended-Upgrade::AutoFixInterruptedDpkg "true";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
Unattended-Upgrade::Automatic-Reboot "false";
EOF

            cat > /usr/local/sbin/security-update.sh <<'EOF'
#!/bin/bash
export DEBIAN_FRONTEND=noninteractive
apt-get update
unattended-upgrade -d
EOF
            ;;
        rhel)
            cat > /usr/local/sbin/security-update.sh <<'EOF'
#!/bin/bash
if command -v dnf >/dev/null 2>&1; then
    dnf -y update --security
else
    yum -y update --security
fi
EOF
            ;;
        arch)
            cat > /usr/local/sbin/security-update.sh <<'EOF'
#!/bin/bash
pacman -Sy --noconfirm
EOF
            ;;
    esac

    chmod 700 /usr/local/sbin/security-update.sh
    echo "0 3 * * 1 root /usr/local/sbin/security-update.sh >> /var/log/security-update.log 2>&1" > /etc/cron.d/security-updates
    chmod 644 /etc/cron.d/security-updates

    if command -v systemctl >/dev/null 2>&1; then
        systemctl restart cron 2>/dev/null || systemctl restart crond 2>/dev/null || true
    fi

    echo "Cron для security updates настроен"
}

# Настройка SSH
setup_ssh() {
    echo "Настройка SSH..."
    # Удаление конфликтующих конфигурационных файлов (если существуют)
    [ -f /etc/ssh/sshd_config.d/50-cloud-init.conf ] && rm -f /etc/ssh/sshd_config.d/50-cloud-init.conf
    [ -f /etc/ssh/sshd_config.d/60-cloudimg-settings.conf ] && rm -f /etc/ssh/sshd_config.d/60-cloudimg-settings.conf

    # Изменение порта только если он ещё не установлен
    if ! grep -Eq "^Port[[:space:]]+$SSH_PORT$" /etc/ssh/sshd_config; then
        sed -i "s/#Port 22/Port $SSH_PORT/" /etc/ssh/sshd_config || true
        sed -i "s/Port 22/Port $SSH_PORT/" /etc/ssh/sshd_config || true
    fi

    # Создание .ssh для root (предполагаем настройку для root)
    mkdir -p ~/.ssh
    chmod 700 ~/.ssh

    # Добавление публичного ключа (только если его нет в authorized_keys)
    if [ -n "$SSH_KEY" ]; then
        if [ -f ~/.ssh/authorized_keys ] && grep -Fq "$SSH_KEY" ~/.ssh/authorized_keys; then
            echo "SSH ключ уже присутствует в ~/.ssh/authorized_keys"
        else
            echo "$SSH_KEY" >> ~/.ssh/authorized_keys
            chmod 600 ~/.ssh/authorized_keys
        fi
    else
        echo "Публичный ключ не предоставлен. Введите публичный ключ SSH:"
        read -r SSH_KEY_INPUT
        if [ -n "$SSH_KEY_INPUT" ]; then
            if [ -f ~/.ssh/authorized_keys ] && grep -Fq "$SSH_KEY_INPUT" ~/.ssh/authorized_keys; then
                echo "Введённый SSH ключ уже присутствует"
            else
                echo "$SSH_KEY_INPUT" >> ~/.ssh/authorized_keys
                chmod 600 ~/.ssh/authorized_keys
            fi
        else
            echo "Ключ не введен. Добавьте его вручную в ~/.ssh/authorized_keys"
        fi
    fi

    # Отключение PasswordAuthentication
    sed -i 's/#PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config
    sed -i 's/PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config
    sed -i 's/#PubkeyAuthentication yes/PubkeyAuthentication yes/' /etc/ssh/sshd_config

    # Перезапуск SSH
    # Проверка синтаксиса конфигурации SSH перед перезапуском
    if command -v sshd >/dev/null 2>&1; then
        if sshd -t -f /etc/ssh/sshd_config 2>/tmp/sshd_test.err; then
            systemctl daemon-reload
            systemctl restart ssh
            echo "SSH настроен на порту $SSH_PORT"
        else
            echo "Ошибка в /etc/ssh/sshd_config. Перезапуск SSH отменён. Вывод ошибки:" 
            cat /tmp/sshd_test.err
            echo "Исправьте конфигурацию и перезапустите SSH вручную." 
        fi
    else
        echo "sshd не найден, пропускаю проверку и перезапуск SSH"
    fi
}

# Настройка UFW
setup_ufw() {
    echo "Настройка UFW..."
    if ! command -v ufw >/dev/null 2>&1; then
        install_pkg ufw
    fi

    # Включить UFW, если ещё не включён
    if ufw status | grep -q "Status: active"; then
        echo "UFW уже активен"
    else
        ufw --force enable
    fi

    # Разрешить loopback (если не настроено явно)
    if ! ufw status | grep -q "ALLOW IN" | true; then
        ufw allow in on lo || true
    fi

    # SSH is opened only temporarily by knockd after a valid knock sequence.
    ufw delete allow "$SSH_PORT/tcp" 2>/dev/null || true

    # Правило для remnanode (2222)


    # Запрет стандартного 22, если ещё не запрещён
    if ! ufw status | grep -q "22/tcp"; then
        ufw deny 22/tcp
    fi

    ufw status
}

# Установка и настройка Fail2ban
setup_fail2ban() {
    echo "Установка Fail2ban..."
    install_pkg fail2ban
    # Если локальный файл уже есть, создаём резервную копию и пропускаем перезапись шаблона
    if [ -f /etc/fail2ban/jail.local ]; then
        echo "/etc/fail2ban/jail.local уже существует — создаю резервную копию и не перезаписываю"
        cp /etc/fail2ban/jail.local /etc/fail2ban/jail.local.backup.$(date +%s)
        SKIP_JAILLOCAL=1
    else
        cp /etc/fail2ban/jail.conf /etc/fail2ban/jail.local
        SKIP_JAILLOCAL=0
    fi

    # Редактирование jail.local
    # Используем quoted heredoc, чтобы shell не выполнял или не подставлял содержимое
    if [ "$SKIP_JAILLOCAL" -eq 0 ]; then
    cat > /etc/fail2ban/jail.local <<'EOF'
#
# WARNING: heavily refactored in 0.9.0 release.  Please review and
#          customize settings for your setup.
#
# Changes:  in most of the cases you should not modify this
#           file, but provide customizations in jail.local file,
#           or separate .conf files under jail.d/ directory, e.g.:
#
# HOW TO ACTIVATE JAILS:
#
# YOU SHOULD NOT MODIFY THIS FILE.
#
# It will probably be overwritten or improved in a distribution update.
#
# Provide customizations in a jail.local file or a jail.d/customisation.local.
# For example to change the default bantime for all jails and to enable the
# ssh-iptables jail the following (uncommented) would appear in the .local file.
# See man 5 jail.conf for details.
#
# [DEFAULT]
# bantime = 1h
#
# [sshd]
# enabled = true
#
# See jail.conf(5) man page for more information



# Comments: use '#' for comment lines and ';' (following a space) for inline comments


[INCLUDES]

#before = paths-distro.conf
before = paths-debian.conf

# The DEFAULT allows a global definition of the options. They can be overridden
# in each jail afterwards.

[DEFAULT]
banaction = iptables
banaction_allports = iptables[type=allports]

[sshd]
enabled = true
port = ssh
filter = sshd
logpath = /var/log/auth.log
maxretry = 2
bantime = 10800
findtime = 10800

[recidive]
enabled = true
logpath = /var/log/fail2ban.log
filter = recidive
action = iptables-allports[name=recidive]
bantime = -1
findtime = 86400
maxretry = 3

[DEFAULT]

#
# MISCELLANEOUS OPTIONS
#

# "bantime.increment" allows to use database for searching of previously banned ip's to increase a 
# default ban time using special formula, default it is banTime * 1, 2, 4, 8, 16, 32...
#bantime.increment = true

# "bantime.rndtime" is the max number of seconds using for mixing with random time 
# to prevent "clever" botnets calculate exact time IP can be unbanned again:
#bantime.rndtime = 

# "bantime.maxtime" is the max number of seconds using the ban time can reach (doesn't grow further)
#bantime.maxtime = 

# "bantime.factor" is a coefficient to calculate exponent growing of the formula or common multiplier,
# default value of factor is 1 and with default value of formula, the ban time 
# grows by 1, 2, 4, 8, 16 ...
#bantime.factor = 1

# "bantime.formula" used by default to calculate next value of ban time, default value below,
# the same ban time growing will be reached by multipliers 1, 2, 4, 8, 16, 32...
#bantime.formula = ban.Time * (1<<(ban.Count if ban.Count<20 else 20)) * banFactor
#
# more aggressive example of formula has the same values only for factor "2.0 / 2.885385" :
#bantime.formula = ban.Time * math.exp(float(ban.Count+1)*banFactor)/math.exp(1*banFactor)

# "bantime.multipliers" used to calculate next value of ban time instead of formula, corresponding
# previously ban count and given "bantime.factor" (for multipliers default is 1);
# following example grows ban time by 1, 2, 4, 8, 16 ... and if last ban count greater as multipliers count, 
# always used last multiplier (64 in example), for factor '1' and original ban time 600 - 10.6 hours
#bantime.multipliers = 1 2 4 8 16 32 64
# following example can be used for small initial ban time (bantime=60) - it grows more aggressive at begin,
# for bantime=60 the multipliers are minutes and equal: 1 min, 5 min, 30 min, 1 hour, 5 hour, 12 hour, 1 day, 2 day
#bantime.multipliers = 1 5 30 60 300 720 1440 2880

# "bantime.overalljails" (if true) specifies the search of IP in the database will be executed 
# cross over all jails, if false (default), only current jail of the ban IP will be searched
#bantime.overalljails = false

# --------------------

# "ignoreself" specifies whether the local resp. own IP addresses should be ignored
# (default is true). Fail2ban will not ban a host which matches such addresses.
#ignoreself = true

# "ignoreip" can be a list of IP addresses, CIDR masks or DNS hosts. Fail2ban
# will not ban a host which matches an address in this list. Several addresses
# can be defined using space (and/or comma) separator.
# Added common private/local ranges (IPv4 + IPv6 link-local/ULA). Replace or
# append any additional trusted/public admin IPs as needed.
ignoreip = 127.0.0.1/8 ::1 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16 fe80::/10 fc00::/7

# External command that will take an tagged arguments to ignore, e.g. <ip>,
# and return true if the IP is to be ignored. False otherwise.
#
# ignorecommand = /path/to/command <ip>
ignorecommand =

# "bantime" is the number of seconds that a host is banned.
bantime  = 10m

# A host is banned if it has generated "maxretry" during the last "findtime"
# seconds.
findtime  = 10m

# "maxretry" is the number of failures before a host get banned.
maxretry = 5

# "maxmatches" is the number of matches stored in ticket (resolvable via tag <matches> in actions).
maxmatches = %(maxretry)s

# "backend" specifies the backend used to get files modification.
# Available options are "pyinotify", "gamin", "polling", "systemd" and "auto".
# This option can be overridden in each jail as well.
#
# pyinotify: requires pyinotify (a file alteration monitor) to be installed.
#              If pyinotify is not installed, Fail2ban will use auto.
# gamin:     requires Gamin (a file alteration monitor) to be installed.
#              If Gamin is not installed, Fail2ban will use auto.
# polling:   uses a polling algorithm which does not require external libraries.
# systemd:   uses systemd python library to access the systemd journal.
#              Specifying "logpath" is not valid for this backend.
#              See "journalmatch" in the jails associated filter config
# auto:      will try to use the following backends, in order:
#              pyinotify, gamin, polling.
#
# Note: if systemd backend is chosen as the default but you enable a jail
#       for which logs are present only in its own log files, specify some other
#       backend for that jail (e.g. polling) and provide empty value for
#       journalmatch. See https://github.com/fail2ban/fail2ban/issues/959#issuecomment-74901200
backend = auto

# "usedns" specifies if jails should trust hostnames in logs,
#   warn when DNS lookups are performed, or ignore all hostnames in logs
#
# yes:   if a hostname is encountered, a DNS lookup will be performed.
# warn:  if a hostname is encountered, a DNS lookup will be performed,
#        but it will be logged as a warning.
# no:    if a hostname is encountered, will not be used for banning,
#        but it will be logged as info.
# raw:   use raw value (no hostname), allow use it for no-host filters/actions (example user)
usedns = warn

# "logencoding" specifies the encoding of the log files handled by the jail
#   This is used to decode the lines from the log file.
#   Typical examples:  "ascii", "utf-8"
#
#   auto:   will use the system locale setting
logencoding = auto

# "enabled" enables the jails.
#  By default all jails are disabled, and it should stay this way.
#  Enable only relevant to your setup jails in your .local or jail.d/*.conf
#
# true:  jail will be enabled and log files will get monitored for changes
# false: jail is not enabled
enabled = false


# "mode" defines the mode of the filter (see corresponding filter implementation for more info).
mode = normal

# "filter" defines the filter to use by the jail.
#  By default jails have names matching their filter name
#
filter = %(__name__)s[mode=%(mode)s]


#
# ACTIONS
#

# Some options used for actions

# Destination email address used solely for the interpolations in
# jail.{conf,local,d/*} configuration files.
destemail = root@localhost

# Sender email address used solely for some actions
sender = root@<fq-hostname>

# E-mail action. Since 0.8.1 Fail2Ban uses sendmail MTA for the
# mailing. Change mta configuration parameter to mail if you want to
# revert to conventional 'mail'.
mta = sendmail

# Default protocol
protocol = tcp

# Specify chain where jumps would need to be added in ban-actions expecting parameter chain
chain = <known/chain>

# Ports to be banned
# Usually should be overridden in a particular jail
port = 0:65535

# Format of user-agent https://tools.ietf.org/html/rfc7231#section-5.5.3
fail2ban_agent = Fail2Ban/%(fail2ban_version)s

#
# Action shortcuts. To be used to define action parameter

# Default banning action (e.g. iptables, iptables-new,
# iptables-multiport, shorewall, etc) It is used to define
# action_* variables. Can be overridden globally or per
# section within jail.local file

# The simplest action to take: ban only
action_ = %(banaction)s[port="%(port)s", protocol="%(protocol)s", chain="%(chain)s"]

# ban & send an e-mail with whois report to the destemail.
action_mw = %(action_)s
            %(mta)s-whois[sender="%(sender)s", dest="%(destemail)s", protocol="%(protocol)s", chain="%(chain)s"]

# ban & send an e-mail with whois report and relevant log lines
# to the destemail.
action_mwl = %(action_)s
             %(mta)s-whois-lines[sender="%(sender)s", dest="%(destemail)s", logpath="%(logpath)s", chain="%(chain)s"]

# See the IMPORTANT note in action.d/xarf-login-attack for when to use this action
#
# ban & send a xarf e-mail to abuse contact of IP address and include relevant log lines
# to the destemail.
action_xarf = %(action_)s
             xarf-login-attack[service=%(__name__)s, sender="%(sender)s", logpath="%(logpath)s", port="%(port)s"]

# ban & send a notification to one or more of the 50+ services supported by Apprise.
# See https://github.com/caronc/apprise/wiki for details on what is supported.
#
# You may optionally over-ride the default configuration line (containing the Apprise URLs)
# by using 'apprise[config="/alternate/path/to/apprise.cfg"]' otherwise
# /etc/fail2ban/apprise.conf is sourced for your supported notification configuration.
# action = %(action_)s
#          apprise

# ban IP on CloudFlare & send an e-mail with whois report and relevant log lines
# to the destemail.
action_cf_mwl = cloudflare[cfuser="%(cfemail)s", cftoken="%(cfapikey)s"]
                %(mta)s-whois-lines[sender="%(sender)s", dest="%(destemail)s", logpath="%(logpath)s", chain="%(chain)s"]

# Report block via blocklist.de fail2ban reporting service API
# 
# See the IMPORTANT note in action.d/blocklist_de.conf for when to use this action.
# Specify expected parameters in file action.d/blocklist_de.local or if the interpolation
# `action_blocklist_de` used for the action, set value of `blocklist_de_apikey`
# in your `jail.local` globally (section [DEFAULT]) or per specific jail section (resp. in 
# corresponding jail.d/my-jail.local file).
#
action_blocklist_de  = blocklist_de[email="%(sender)s", service="%(__name__)s", apikey="%(blocklist_de_apikey)s", agent="%(fail2ban_agent)s"]

# Report ban via abuseipdb.com.
#
# See action.d/abuseipdb.conf for usage example and details.
#
action_abuseipdb = abuseipdb

# Choose default action.  To change, just override value of 'action' with the
# interpolation to the chosen action shortcut (e.g.  action_mw, action_mwl, etc) in jail.local
# globally (section [DEFAULT]) or per specific section
action = %(action_)s


#
# JAILS
#

#
# SSH servers
#

#[sshd]

# To use more aggressive sshd modes set filter parameter "mode" in jail.local:
# normal (default), ddos, extra or aggressive (combines all).
# See "tests/files/logs/sshd" or "filter.d/sshd.conf" for usage example and details.
#mode   = normal
#port    = ssh
#logpath = %(sshd_log)s
#backend = %(sshd_backend)s


[dropbear]

port     = ssh
logpath  = %(dropbear_log)s
backend  = %(dropbear_backend)s


[selinux-ssh]

port     = ssh
logpath  = %(auditd_log)s


#
# HTTP servers
#

[apache-auth]

port     = http,https
logpath  = %(apache_error_log)s


[apache-badbots]
# Ban hosts which agent identifies spammer robots crawling the web
# for email addresses. The mail outputs are buffered.
port     = http,https
logpath  = %(apache_access_log)s
bantime  = 48h
maxretry = 1


[apache-noscript]

port     = http,https
logpath  = %(apache_error_log)s


[apache-overflows]

port     = http,https
logpath  = %(apache_error_log)s
maxretry = 2


[apache-nohome]

port     = http,https
logpath  = %(apache_error_log)s
maxretry = 2


[apache-botsearch]

port     = http,https
logpath  = %(apache_error_log)s
maxretry = 2


[apache-fakegooglebot]

port     = http,https
logpath  = %(apache_access_log)s
maxretry = 1
ignorecommand = %(fail2ban_confpath)s/filter.d/ignorecommands/apache-fakegooglebot <ip>


[apache-modsecurity]

port     = http,https
logpath  = %(apache_error_log)s
maxretry = 2


[apache-shellshock]

port    = http,https
logpath = %(apache_error_log)s
maxretry = 1


[openhab-auth]

filter = openhab
banaction = %(banaction_allports)s
logpath = /opt/openhab/logs/request.log


# To use more aggressive http-auth modes set filter parameter "mode" in jail.local:
# normal (default), aggressive (combines all), auth or fallback
# See "tests/files/logs/nginx-http-auth" or "filter.d/nginx-http-auth.conf" for usage example and details.
[nginx-http-auth]
# mode = normal
port    = http,https
logpath = %(nginx_error_log)s

# To use 'nginx-limit-req' jail you should have `ngx_http_limit_req_module` 
# and define `limit_req` and `limit_req_zone` as described in nginx documentation
# http://nginx.org/en/docs/http/ngx_http_limit_req_module.html
# or for example see in 'config/filter.d/nginx-limit-req.conf'
[nginx-limit-req]
port    = http,https
logpath = %(nginx_error_log)s

[nginx-botsearch]

port     = http,https
logpath  = %(nginx_error_log)s

[nginx-bad-request]
port    = http,https
logpath = %(nginx_access_log)s

# Ban attackers that try to use PHP's URL-fopen() functionality
# through GET/POST variables. - Experimental, with more than a year
# of usage in production environments.

[php-url-fopen]

port    = http,https
logpath = %(nginx_access_log)s
          %(apache_access_log)s


[suhosin]

port    = http,https
logpath = %(suhosin_log)s


[lighttpd-auth]
# Same as above for Apache's mod_auth
# It catches wrong authentifications
port    = http,https
logpath = %(lighttpd_error_log)s


#
# Webmail and groupware servers
#

[roundcube-auth]

port     = http,https
logpath  = %(roundcube_errors_log)s
# Use following line in your jail.local if roundcube logs to journal.
#backend = %(syslog_backend)s


[openwebmail]

port     = http,https
logpath  = /var/log/openwebmail.log


[horde]

port     = http,https
logpath  = /var/log/horde/horde.log


[groupoffice]

port     = http,https
logpath  = /home/groupoffice/log/info.log


[sogo-auth]
# Monitor SOGo groupware server
# without proxy this would be:
# port    = 20000
port     = http,https
logpath  = /var/log/sogo/sogo.log


[tine20]

logpath  = /var/log/tine20/tine20.log
port     = http,https


#
# Web Applications
#
#

[drupal-auth]

port     = http,https
logpath  = %(syslog_daemon)s
backend  = %(syslog_backend)s

[guacamole]

port     = http,https
logpath  = /var/log/tomcat*/catalina.out
#logpath  = /var/log/guacamole.log

[monit]
#Ban clients brute-forcing the monit gui login
port = 2812
logpath  = /var/log/monit
           /var/log/monit.log


[webmin-auth]

port    = 10000
logpath = %(syslog_authpriv)s
backend = %(syslog_backend)s


[froxlor-auth]

port    = http,https
logpath  = %(syslog_authpriv)s
backend  = %(syslog_backend)s


#
# HTTP Proxy servers
#
#

[squid]

port     =  80,443,3128,8080
logpath = /var/log/squid/access.log


[3proxy]

port    = 3128
logpath = /var/log/3proxy.log


#
# FTP servers
#


[proftpd]

port     = ftp,ftp-data,ftps,ftps-data
logpath  = %(proftpd_log)s
backend  = %(proftpd_backend)s


[pure-ftpd]

port     = ftp,ftp-data,ftps,ftps-data
logpath  = %(pureftpd_log)s
backend  = %(pureftpd_backend)s


[gssftpd]

port     = ftp,ftp-data,ftps,ftps-data
logpath  = %(syslog_daemon)s
backend  = %(syslog_backend)s


[wuftpd]

port     = ftp,ftp-data,ftps,ftps-data
logpath  = %(wuftpd_log)s
backend  = %(wuftpd_backend)s


[vsftpd]
# or overwrite it in jails.local to be
# logpath = %(syslog_authpriv)s
# if you want to rely on PAM failed login attempts
# vsftpd's failregex should match both of those formats
port     = ftp,ftp-data,ftps,ftps-data
logpath  = %(vsftpd_log)s


#
# Mail servers
#

# ASSP SMTP Proxy Jail
[assp]

port     = smtp,465,submission
logpath  = /root/path/to/assp/logs/maillog.txt


[courier-smtp]

port     = smtp,465,submission
logpath  = %(syslog_mail)s
backend  = %(syslog_backend)s


[postfix]
# To use another modes set filter parameter "mode" in jail.local:
mode    = more
port    = smtp,465,submission
logpath = %(postfix_log)s
backend = %(postfix_backend)s


[postfix-rbl]

filter   = postfix[mode=rbl]
port     = smtp,465,submission
logpath  = %(postfix_log)s
backend  = %(postfix_backend)s
maxretry = 1


[sendmail-auth]

port    = submission,465,smtp
logpath = %(syslog_mail)s
backend = %(syslog_backend)s


[sendmail-reject]
# To use more aggressive modes set filter parameter "mode" in jail.local:
# normal (default), extra or aggressive
# See "tests/files/logs/sendmail-reject" or "filter.d/sendmail-reject.conf" for usage example and details.
#mode    = normal
port     = smtp,465,submission
logpath  = %(syslog_mail)s
backend  = %(syslog_backend)s


[qmail-rbl]

filter  = qmail
port    = smtp,465,submission
logpath = /service/qmail/log/main/current


# dovecot defaults to logging to the mail syslog facility
# but can be set by syslog_facility in the dovecot configuration.
[dovecot]

port    = pop3,pop3s,imap,imaps,submission,465,sieve
logpath = %(dovecot_log)s
backend = %(dovecot_backend)s


[sieve]

port   = smtp,465,submission
logpath = %(dovecot_log)s
backend = %(dovecot_backend)s


[solid-pop3d]

port    = pop3,pop3s
logpath = %(solidpop3d_log)s


[exim]
# see filter.d/exim.conf for further modes supported from filter:
#mode = normal
port   = smtp,465,submission
logpath = %(exim_main_log)s


[exim-spam]

port   = smtp,465,submission
logpath = %(exim_main_log)s


[kerio]

port    = imap,smtp,imaps,465
logpath = /opt/kerio/mailserver/store/logs/security.log


#
# Mail servers authenticators: might be used for smtp,ftp,imap servers, so
# all relevant ports get banned
#

[courier-auth]

port     = smtp,465,submission,imap,imaps,pop3,pop3s
logpath  = %(syslog_mail)s
backend  = %(syslog_backend)s


[postfix-sasl]

filter   = postfix[mode=auth]
port     = smtp,465,submission,imap,imaps,pop3,pop3s
# You might consider monitoring /var/log/mail.warn instead if you are
# running postfix since it would provide the same log lines at the
# "warn" level but overall at the smaller filesize.
logpath  = %(postfix_log)s
backend  = %(postfix_backend)s


[perdition]

port   = imap,imaps,pop3,pop3s
logpath = %(syslog_mail)s
backend = %(syslog_backend)s


[squirrelmail]

port = smtp,465,submission,imap,imap2,imaps,pop3,pop3s,http,https,socks
logpath = /var/lib/squirrelmail/prefs/squirrelmail_access_log


[cyrus-imap]

port   = imap,imaps
logpath = %(syslog_mail)s
backend = %(syslog_backend)s


[uwimap-auth]

port   = imap,imaps
logpath = %(syslog_mail)s
backend = %(syslog_backend)s


#
#
# DNS servers
#


# !!! WARNING !!!
#   Since UDP is connection-less protocol, spoofing of IP and imitation
#   of illegal actions is way too simple.  Thus enabling of this filter
#   might provide an easy way for implementing a DoS against a chosen
#   victim. See
#    http://nion.modprobe.de/blog/archives/690-fail2ban-+-dns-fail.html
#   Please DO NOT USE this jail unless you know what you are doing.
#
# IMPORTANT: see filter.d/named-refused for instructions to enable logging
# This jail blocks UDP traffic for DNS requests.
# [named-refused-udp]
#
# filter   = named-refused
# port     = domain,953
# protocol = udp
# logpath  = /var/log/named/security.log

# IMPORTANT: see filter.d/named-refused for instructions to enable logging
# This jail blocks TCP traffic for DNS requests.

[named-refused]

port     = domain,953
logpath  = /var/log/named/security.log


[nsd]

port     = 53
action_  = %(default/action_)s[name=%(__name__)s-tcp, protocol="tcp"]
           %(default/action_)s[name=%(__name__)s-udp, protocol="udp"]
logpath = /var/log/nsd.log


#
# Miscellaneous
#

[asterisk]

port     = 5060,5061
action_  = %(default/action_)s[name=%(__name__)s-tcp, protocol="tcp"]
           %(default/action_)s[name=%(__name__)s-udp, protocol="udp"]
logpath  = /var/log/asterisk/messages
maxretry = 10


[freeswitch]

port     = 5060,5061
action_  = %(default/action_)s[name=%(__name__)s-tcp, protocol="tcp"]
           %(default/action_)s[name=%(__name__)s-udp, protocol="udp"]
logpath  = /var/log/freeswitch.log
maxretry = 10


# enable adminlog; it will log to a file inside znc's directory by default.
[znc-adminlog]

port     = 6667
logpath  = /var/lib/znc/moddata/adminlog/znc.log


# To log wrong MySQL access attempts add to /etc/my.cnf in [mysqld] or
# equivalent section:
# log-warnings = 2
#
# for syslog (daemon facility)
# [mysqld_safe]
# syslog
#
# for own logfile
# [mysqld]
# log-error=/var/log/mysqld.log
[mysqld-auth]

port     = 3306
logpath  = %(mysql_log)s
backend  = %(mysql_backend)s


[mssql-auth]
# Default configuration for Microsoft SQL Server for Linux
# See the 'mssql-conf' manpage how to change logpath or port
logpath = /var/opt/mssql/log/errorlog
port = 1433
filter = mssql-auth


# Log wrong MongoDB auth (for details see filter 'filter.d/mongodb-auth.conf')
[mongodb-auth]
# change port when running with "--shardsvr" or "--configsvr" runtime operation
port     = 27017
logpath  = /var/log/mongodb/mongodb.log


# Jail for more extended banning of persistent abusers
# !!! WARNINGS !!!
# 1. Make sure that your loglevel specified in fail2ban.conf/.local
#    is not at DEBUG level -- which might then cause fail2ban to fall into
#    an infinite loop constantly feeding itself with non-informative lines
# 2. Increase dbpurgeage defined in fail2ban.conf to e.g. 648000 (7.5 days)
#    to maintain entries for failed logins for sufficient amount of time
#[recidive]

#logpath  = /var/log/fail2ban.log
#banaction = %(banaction_allports)s
#bantime  = 1w
#findtime = 1d


# Generic filter for PAM. Has to be used with action which bans all
# ports such as iptables-allports, shorewall

[pam-generic]
# pam-generic filter can be customized to monitor specific subset of 'tty's
banaction = %(banaction_allports)s
logpath  = %(syslog_authpriv)s
backend  = %(syslog_backend)s


[xinetd-fail]

banaction = iptables-multiport-log
logpath   = %(syslog_daemon)s
backend   = %(syslog_backend)s
maxretry  = 2


# stunnel - need to set port for this
[stunnel]

logpath = /var/log/stunnel4/stunnel.log


[ejabberd-auth]

port    = 5222
logpath = /var/log/ejabberd/ejabberd.log


[counter-strike]

logpath = /opt/cstrike/logs/L[0-9]*.log
tcpport = 27030,27031,27032,27033,27034,27035,27036,27037,27038,27039
udpport = 1200,27000,27001,27002,27003,27004,27005,27006,27007,27008,27009,27010,27011,27012,27013,27014,27015
action_  = %(default/action_)s[name=%(__name__)s-tcp, port="%(tcpport)s", protocol="tcp"]
           %(default/action_)s[name=%(__name__)s-udp, port="%(udpport)s", protocol="udp"]

[softethervpn]
port     = 500,4500
protocol = udp
logpath  = /usr/local/vpnserver/security_log/*/sec.log

[gitlab]
port    = http,https
logpath = /var/log/gitlab/gitlab-rails/application.log

[grafana]
port    = http,https
logpath = /var/log/grafana/grafana.log

[bitwarden]
port    = http,https
logpath = /home/*/bwdata/logs/identity/Identity/log.txt

[centreon]
port    = http,https
logpath = /var/log/centreon/login.log

# consider low maxretry and a long bantime
# nobody except your own Nagios server should ever probe nrpe
[nagios]

logpath  = %(syslog_daemon)s     ; nrpe.cfg may define a different log_facility
backend  = %(syslog_backend)s
maxretry = 1


[oracleims]
# see "oracleims" filter file for configuration requirement for Oracle IMS v6 and above
logpath = /opt/sun/comms/messaging64/log/mail.log_current
banaction = %(banaction_allports)s

[directadmin]
logpath = /var/log/directadmin/login.log
port = 2222

[portsentry]
logpath  = /var/lib/portsentry/portsentry.history
maxretry = 1

[pass2allow-ftp]
# this pass2allow example allows FTP traffic after successful HTTP authentication
port         = ftp,ftp-data,ftps,ftps-data
# knocking_url variable must be overridden to some secret value in jail.local
knocking_url = /knocking/
filter       = apache-pass[knocking_url="%(knocking_url)s"]
# access log of the website with HTTP auth
logpath      = %(apache_access_log)s
blocktype    = RETURN
returntype   = DROP
action       = %(action_)s[blocktype=%(blocktype)s, returntype=%(returntype)s,
                        actionstart_on_demand=false, actionrepair_on_unban=true]
bantime      = 1h
maxretry     = 1
findtime     = 1


[murmur]
# AKA mumble-server
port     = 64738
action_  = %(default/action_)s[name=%(__name__)s-tcp, protocol="tcp"]
           %(default/action_)s[name=%(__name__)s-udp, protocol="udp"]
logpath  = /var/log/mumble-server/mumble-server.log


[screensharingd]
# For Mac OS Screen Sharing Service (VNC)
logpath  = /var/log/system.log
logencoding = utf-8

[haproxy-http-auth]
# HAProxy by default doesn't log to file you'll need to set it up to forward
# logs to a syslog server which would then write them to disk.
# See "haproxy-http-auth" filter for a brief cautionary note when setting
# maxretry and findtime.
logpath  = /var/log/haproxy.log

[slapd]
port    = ldap,ldaps
logpath = /var/log/slapd.log

[domino-smtp]
port    = smtp,ssmtp
logpath = /home/domino01/data/IBM_TECHNICAL_SUPPORT/console.log

[phpmyadmin-syslog]
port    = http,https
logpath = %(syslog_authpriv)s
backend = %(syslog_backend)s


[zoneminder]
# Zoneminder HTTP/HTTPS web interface auth
# Logs auth failures to apache2 error log
port    = http,https
logpath = %(apache_error_log)s

[traefik-auth]
# to use 'traefik-auth' filter you have to configure your Traefik instance,
# see `filter.d/traefik-auth.conf` for details and service example.
port    = http,https
logpath = /var/log/traefik/access.log

[scanlogd]
logpath = %(syslog_local0)s
banaction = %(banaction_allports)s

[monitorix]
port	= 8080
logpath = /var/log/monitorix-httpd

EOF

    fi

    systemctl enable fail2ban
    # Проверка конфигурации Fail2ban (если доступен серверный бинарник)
    if command -v fail2ban-server >/dev/null 2>&1; then
        if fail2ban-server -t 2>/tmp/fail2ban_test.err; then
            systemctl enable fail2ban
            systemctl start fail2ban
            systemctl restart fail2ban || true
            echo "Fail2ban настроен"
        else
            echo "Ошибка в конфигурации Fail2ban. Сервис не запущен. Вывод ошибки:"
            cat /tmp/fail2ban_test.err
            echo "Исправьте /etc/fail2ban/jail.local или другие конфиги и запустите fail2ban вручную." 
        fi
    else
        systemctl enable fail2ban
        systemctl start fail2ban
        echo "Fail2ban (бинарник не найден) — попытка включения выполнена" 
    fi
}

# Отключение ping
disable_ping() {
    echo "Отключение ping..."
    # Резервная копия (только если ещё не создана)
    if [ ! -f /etc/ufw/before.rules.backup ]; then
        cp /etc/ufw/before.rules /etc/ufw/before.rules.backup
    else
        echo "/etc/ufw/before.rules.backup уже существует"
    fi

    # Добавление правил только если аналогичный блок ещё не добавлен
    if grep -q "-A ufw-before-input -p icmp --icmp-type echo-request -j DROP" /etc/ufw/before.rules 2>/dev/null; then
        echo "Правила для отключения ping уже присутствуют в /etc/ufw/before.rules"
    else
    cat >> /etc/ufw/before.rules <<EOF
#
# rules.before
#
# Rules that should be run before the ufw command line added rules. Custom
# rules should be added to one of these chains:
#   ufw-before-input
#   ufw-before-output
#   ufw-before-forward
#

# Don't delete these required lines, otherwise there will be errors
*filter
:ufw-before-input - [0:0]
:ufw-before-output - [0:0]
:ufw-before-forward - [0:0]
:ufw-not-local - [0:0]
# End required lines


# allow all on loopback
-A ufw-before-input -i lo -j ACCEPT
-A ufw-before-output -o lo -j ACCEPT

# quickly process packets for which we already have a connection
-A ufw-before-input -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A ufw-before-output -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A ufw-before-forward -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT

# drop INVALID packets (logs these in loglevel medium and higher)
-A ufw-before-input -m conntrack --ctstate INVALID -j ufw-logging-deny
-A ufw-before-input -m conntrack --ctstate INVALID -j DROP

# ok icmp codes for INPUT
-A ufw-before-input -p icmp --icmp-type destination-unreachable -j DROP
-A ufw-before-input -p icmp --icmp-type time-exceeded -j DROP
-A ufw-before-input -p icmp --icmp-type parameter-problem -j DROP
-A ufw-before-input -p icmp --icmp-type echo-request -j DROP
-A ufw-before-input -p icmp --icmp-type source-quench -j DROP

# ok icmp code for FORWARD
-A ufw-before-forward -p icmp --icmp-type destination-unreachable -j DROP
-A ufw-before-forward -p icmp --icmp-type time-exceeded -j DROP
-A ufw-before-forward -p icmp --icmp-type parameter-problem -j DROP
-A ufw-before-forward -p icmp --icmp-type echo-request -j DROP

# allow dhcp client to work
-A ufw-before-input -p udp --sport 67 --dport 68 -j ACCEPT

#
# ufw-not-local
#
-A ufw-before-input -j ufw-not-local

# if LOCAL, RETURN
-A ufw-not-local -m addrtype --dst-type LOCAL -j RETURN

# if MULTICAST, RETURN
-A ufw-not-local -m addrtype --dst-type MULTICAST -j RETURN

# if BROADCAST, RETURN
-A ufw-not-local -m addrtype --dst-type BROADCAST -j RETURN

# all other non-local packets are dropped
-A ufw-not-local -m limit --limit 3/min --limit-burst 10 -j ufw-logging-deny
-A ufw-not-local -j DROP

# allow MULTICAST mDNS for service discovery (be sure the MULTICAST line above
# is uncommented)
-A ufw-before-input -p udp -d 224.0.0.251 --dport 5353 -j ACCEPT

# allow MULTICAST UPnP for service discovery (be sure the MULTICAST line above
# is uncommented)
-A ufw-before-input -p udp -d 239.255.255.250 --dport 1900 -j ACCEPT

# don't delete the 'COMMIT' line or these rules won't be processed
COMMIT

EOF

    fi

    # Применяем правила UFW и проверяем статус
    if ufw --force disable && ufw --force enable; then
        echo "Ping отключен"
    else
        echo "Ошибка при применении правил UFW. Восстанавливаю резервную копию before.rules и уведомляю пользователя."
        cp /etc/ufw/before.rules.backup /etc/ufw/before.rules || true
        echo "Проверьте /etc/ufw/before.rules и выполните 'ufw reload' вручную." 
    fi
}

# Установка knockd
# Установка knockd
setup_knockd() {
    echo "Установка knockd..."
    
    # Запрос последовательности портов для knock
    echo "Введите последовательность портов для port knocking (по умолчанию: 7000,8000,9000):"
    read -r KNOCK_SEQUENCE
    KNOCK_SEQUENCE="${KNOCK_SEQUENCE:-7000,8000,9000}"
    
    case "$SYSTEM" in
        debian)
            apt-get update -y
            ;;
        rhel)
            if command -v dnf >/dev/null 2>&1; then
                dnf makecache -y
            else
                yum makecache -y
            fi
            ;;
        arch)
            pacman -Sy --noconfirm
            ;;
    esac
    if dpkg -s knockd >/dev/null 2>&1 || command -v knockd >/dev/null 2>&1; then
        echo "knockd уже установлен, пропускаю установку"
    else
        install_pkg knockd
    fi

    # Конфигурация knockd.conf
    cat > /etc/knockd.conf <<EOF
[options]
UseSyslog

[openSSH]
sequence = $KNOCK_SEQUENCE
seq_timeout = 20
tcpflags = syn
start_command = /bin/bash -c "/usr/sbin/ufw delete allow from %IP% to any port $SSH_PORT proto tcp >/dev/null 2>&1 || true; /usr/sbin/ufw allow from %IP% to any port $SSH_PORT proto tcp"
cmd_timeout = 60
stop_command = /bin/bash -c "/usr/sbin/ufw delete allow from %IP% to any port $SSH_PORT proto tcp"
EOF

    # UFW must be able to update /etc/ufw/user.rules when knockd opens SSH.
    mkdir -p /etc/systemd/system/knockd.service.d
    cat > /etc/systemd/system/knockd.service.d/ufw.conf <<'EOF'
[Service]
User=root
Group=root
NoNewPrivileges=no
ProtectSystem=off
EOF

    systemctl daemon-reload

    # Определение интерфейса
    INTERFACE=$(ip route | grep default | awk '{print $5}')
    if [ -z "$INTERFACE" ]; then
        INTERFACE="eth0"  # По умолчанию
    fi

    # Конфигурация /etc/default/knockd
    sed -i 's/START_KNOCKD=0/START_KNOCKD=1/' /etc/default/knockd || true
    # Установить KNOCKD_OPTS или заменить существующую строку
    if grep -q "KNOCKD_OPTS" /etc/default/knockd 2>/dev/null; then
        sed -i "s|^#\?KNOCKD_OPTS=.*|KNOCKD_OPTS=\"-i $INTERFACE\"|" /etc/default/knockd || true
    else
        echo "KNOCKD_OPTS=\"-i $INTERFACE\"" >> /etc/default/knockd
    fi

    # Debian's packaged knockd unit can be static and therefore does not start
    # after reboot. Use a native unit with an explicit multi-user target.
    cat > /etc/systemd/system/knockd-autostart.service <<EOF
[Unit]
Description=Start knockd after network initialization
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/bin/systemctl start knockd.service
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable knockd-autostart.service

    # Простая проверка конфигурации knockd — наличие ключевого параметра sequence
    if [ -f /etc/knockd.conf ]; then
        if grep -q "sequence" /etc/knockd.conf; then
            if systemctl cat knockd 2>/dev/null | grep -q '^\[Install\]'; then
                systemctl enable knockd
            else
                echo "knockd использует SysV-конфигурацию без [Install]; включение через systemctl enable не требуется"
            fi
            if systemctl restart knockd; then
                echo "Knockd настроен на интерфейсе $INTERFACE с последовательностью: $KNOCK_SEQUENCE"
            else
                echo "Не удалось запустить knockd. Проверьте: systemctl status knockd"
            fi
        else
            echo "В /etc/knockd.conf не найдено 'sequence'. Knockd не запущен. Проверьте конфигурацию." 
        fi
    else
        echo "/etc/knockd.conf не найден — пропускаю запуск knockd"
    fi
}

# Отключение IPv6
disable_ipv6() {
    echo "Отключение IPv6..."
    # Резервная копия файла sysctl.conf
    cp /etc/sysctl.conf /etc/sysctl.conf.backup || true

    cat >> /etc/sysctl.conf <<EOF
#
# /etc/sysctl.conf - Configuration file for setting system variables
# See /etc/sysctl.d/ for additional system variables.
# See sysctl.conf (5) for information.
#

#kernel.domainname = example.com

# Uncomment the following to stop low-level messages on console
#kernel.printk = 3 4 1 3

###################################################################
# Functions previously found in netbase
#

# Uncomment the next two lines to enable Spoof protection (reverse-path filter)
# Turn on Source Address Verification in all interfaces to
# prevent some spoofing attacks
#net.ipv4.conf.default.rp_filter=1
#net.ipv4.conf.all.rp_filter=1

# Uncomment the next line to enable TCP/IP SYN cookies
# See http://lwn.net/Articles/277146/
# Note: This may impact IPv6 TCP sessions too
#net.ipv4.tcp_syncookies=1

# Uncomment the next line to enable packet forwarding for IPv4
#net.ipv4.ip_forward=1

# Uncomment the next line to enable packet forwarding for IPv6
#  Enabling this option disables Stateless Address Autoconfiguration
#  based on Router Advertisements for this host
#net.ipv6.conf.all.forwarding=1


###################################################################
###################################################################
# Additional settings - these settings can improve the network
# security of the host and prevent against some network attacks
# including spoofing attacks and man in the middle attacks through
# redirection. Some network environments, however, require that these
# settings are disabled so review and enable them as needed.
#
# Do not accept ICMP redirects (prevent MITM attacks)
#net.ipv4.conf.all.accept_redirects = 0
#net.ipv4.conf.default.accept_redirects = 0
# _or_
# Accept ICMP redirects only for gateways listed in our default
# gateway list (enabled by default)
# net.ipv4.conf.all.secure_redirects = 1
#
# Do not send ICMP redirects (we are not a router)
#net.ipv4.conf.all.send_redirects = 0
#
# Log Martian Packets
#net.ipv4.conf.all.log_martians = 1
#

###################################################################
# Magic system request Key
# 0=disable, 1=enable all, >1 bitmask of sysrq functions
# See https://www.kernel.org/doc/html/latest/admin-guide/sysrq.html
# for what other values do
#kernel.sysrq=438

net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1
EOF
    # Применяем sysctl и проверяем на ошибки
    if sysctl -p 2>/tmp/sysctl_test.err; then
        echo "IPv6 отключен"
    else
        echo "Ошибка при применении /etc/sysctl.conf. Восстанавливаю резервную копию и вывожу ошибку:" 
        cat /tmp/sysctl_test.err
        cp /etc/sysctl.conf.backup /etc/sysctl.conf || true
        echo "Восстановлен /etc/sysctl.conf.backup — исправьте конфигурацию вручную." 
    fi
}

enable_bbr() {
    echo "Включение BBR..."

    modprobe tcp_bbr 2>/dev/null || true

    if ! sysctl net.ipv4.tcp_available_congestion_control 2>/dev/null | grep -qw bbr; then
        echo "BBR недоступен в текущем ядре. Пропускаю настройку."
        return 0
    fi

    mkdir -p /etc/sysctl.d
    BBR_CONF_CREATED=0
    if [ ! -f /etc/sysctl.d/99-bbr.conf ]; then
        cat > /etc/sysctl.d/99-bbr.conf <<'EOF'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
EOF
        BBR_CONF_CREATED=1
    fi

    if sysctl -p /etc/sysctl.d/99-bbr.conf >/tmp/bbr_sysctl_test.out 2>/tmp/bbr_sysctl_test.err; then
        echo "BBR включен"
    else
        echo "Ошибка при применении настроек BBR:"
        cat /tmp/bbr_sysctl_test.err
        if [ "$BBR_CONF_CREATED" -eq 1 ]; then
            rm -f /etc/sysctl.d/99-bbr.conf
        fi
        return 1
    fi
}


# Основной поток
main() {
    update_system
    setup_ssh
    setup_ufw
    setup_fail2ban
    setup_security_cron
    disable_ping
    disable_ipv6
    enable_bbr
    setup_knockd


    echo "Настройка завершена. Перезагрузите сервер для применения всех изменений: sudo reboot"
}

# Запуск
if [ "$EUID" -ne 0 ]; then
    echo "Запустите скрипт с sudo"
    exit 1
fi

main "$@"