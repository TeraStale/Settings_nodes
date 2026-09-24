#!/bin/bash
# Скрипт для проверки доступа sudo и запуска setup_server.sh без скачивания с GitHub

# Цвета для вывода
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Функция для проверки sudo доступа
check_sudo_access() {
    echo -e "${YELLOW}[*] Проверка доступа к sudo...${NC}"
    
    # Проверка наличия sudo команды
    if ! command -v sudo &> /dev/null; then
        echo -e "${RED}[X] sudo не установлен на этой системе${NC}"
        return 1
    fi
    
    # Проверка возможности использования sudo без пароля
    if sudo -n true 2>/dev/null; then
        echo -e "${GREEN}[✓] sudo доступен без пароля${NC}"
        return 0
    else
        # Попытка выполнить sudo с интерактивным вводом пароля
        echo -e "${YELLOW}[*] Требуется пароль для sudo${NC}"
        if sudo -v 2>/dev/null; then
            echo -e "${GREEN}[✓] sudo успешно проверен${NC}"
            return 0
        else
            echo -e "${RED}[X] Не удается получить доступ к sudo${NC}"
            return 1
        fi
    fi
}

# Основная логика
main() {
    echo "======================================"
    echo "  Проверка и запуск setup_server.sh"
    echo "======================================"
    echo ""
    
    # Проверяем доступ к sudo
    if check_sudo_access; then
        echo ""
        echo -e "${GREEN}[✓] Доступ к sudo подтвержден${NC}"
        echo ""
        
        # Определяем путь к скрипту setup_server.sh
        SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
        SETUP_SCRIPT="$SCRIPT_DIR/setup_server.sh"
        
        if [ -f "$SETUP_SCRIPT" ]; then
            echo -e "${GREEN}[✓] Найден скрипт: $SETUP_SCRIPT${NC}"
            echo ""
            echo "Параметры для запуска:"
            echo "  SSH_KEY - публичный ключ SSH (обязательный)"
            echo "  SSH_PORT - порт SSH (опционально, по умолчанию 10022)"
            echo ""
            echo "Пример: $0 \"ssh-rsa AAAA... user@host\" 2222"
            echo ""
            
            # Проверяем наличие параметров
            if [ -z "$1" ]; then
                echo -e "${YELLOW}[!] SSH ключ не предоставлен. Введите публичный ключ SSH:${NC}"
                read -r SSH_KEY
            else
                SSH_KEY="$1"
            fi
            
            SSH_PORT="${2:-10022}"
            
            if [ -z "$SSH_KEY" ]; then
                echo -e "${RED}[X] SSH ключ пуст. Отмена.${NC}"
                return 1
            fi
            
            echo ""
            echo -e "${YELLOW}[*] Запуск setup_server.sh с параметрами:${NC}"
            echo "    SSH_PORT: $SSH_PORT"
            echo "    SSH_KEY: ${SSH_KEY:0:50}..."
            echo ""
            
            # Запускаем скрипт без скачивания (локальный файл)
            sudo "$SETUP_SCRIPT" "$SSH_KEY" "$SSH_PORT"
            
            if [ $? -eq 0 ]; then
                echo ""
                echo -e "${GREEN}[✓] Скрипт выполнен успешно${NC}"
                return 0
            else
                echo ""
                echo -e "${RED}[X] Ошибка при выполнении скрипта${NC}"
                return 1
            fi
        else
            echo -e "${RED}[X] Скрипт не найден: $SETUP_SCRIPT${NC}"
            return 1
        fi
    else
        echo ""
        echo -e "${RED}[X] Не удается запустить скрипт без доступа к sudo${NC}"
        echo -e "${YELLOW}[*] Инструкции для получения доступа к sudo:${NC}"
        echo "    1. Добавьте вашего пользователя в группу sudo: sudo usermod -aG sudo \$USER"
        echo "    2. Или используйте прямой доступ root: su -"
        echo "    3. Или добавьте команду в sudoers без пароля (sudo visudo)"
        return 1
    fi
}

# Запуск main функции
main "$@"
