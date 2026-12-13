# WordPress на AWS через Ansible
Автоматизовано розгортання WordPress на двох AWS EC2 з Ubuntu 22.04. На вебсервері працюють WordPress, Nginx і контейнер моніторингу, а MySQL розгорнуто окремо. Конфігурацію обох серверів застосовує Ansible через site.yml.

## Схема розгортання

**Браузер** → **Nginx → WordPress** (`dz4-web`) → **MySQL** (`dz4-db`)

Для розгортання використано два EC2 з Ubuntu 22.04. Ansible встановлює Docker і Compose на обох інстансах. 
На `dz4-db` він запускає MySQL, а на `dz4-web` - WordPress і контейнер моніторингу.
Nginx на `dz4-web` працює як системна служба.

Коли відкривається `wp.aelil.pp.ua`, запит потрапляє на Nginx. Він передає його контейнеру WordPress через `127.0.0.1:8080`. WordPress звертається до MySQL за приватною IP-адресою `dz4-db` на порту `3306`. Контейнер моніторингу раз на 30 секунд перевіряє, чи WordPress відповідає через Nginx.

A-запис `wp.aelil.pp.ua` у Route 53 спрямовує браузер на публічну IPv4-адресу `dz4-web`.

<img width="1823" height="248" alt="image" src="https://github.com/user-attachments/assets/8572c510-5ae2-453e-9d90-33b98f8f2616" />

<img width="1203" height="268" alt="image" src="https://github.com/user-attachments/assets/72469a58-8054-4c3e-9be1-c1bf301041b6" />

## Розгортання через Ansible

Плейбук `site.yml` виконує завдання в такому порядку.

1. **Docker на `web` і `db`.** Роль `docker` додає APT-репозиторій Docker, встановлює Docker Engine і Compose Plugin, запускає службу Docker та вмикає автозапуск.
2. **MySQL на `db`.** Завдання з `roles/wordpress/tasks/database.yml` формують файл `.env` із Jinja2-шаблону, запускають MySQL через Docker Compose і чекають на успішне виконання запиту з автентифікацією.
3. **WordPress на `web`.** Завдання з `roles/wordpress/tasks/main.yml` перевіряють доступність порту MySQL із вебсервера, формують файл `.env` і запускають контейнер WordPress.
4. **Nginx на `web`.** Роль `nginx` створює конфігурацію reverse proxy з шаблону `nginx.conf.j2`. У разі зміни конфігурації handler виконує `nginx -t` і після успішної перевірки перезапускає службу.
5. **Моніторинг на `web`.** Роль `monitoring` запускає контейнер для HTTP-перевірки WordPress. Контейнер приблизно раз на 30 секунд надсилає запит до `/wp-admin/install.php` через Nginx і записує результат у лог.

### Запуск окремої ролі

Команда нижче застосовує роль `nginx` лише до групи `web`.

```
ansible-playbook -i inventory.ini site.yml --limit web --tags nginx --ask-vault-pass
```

### Інвентар і паролі

Створити робочий `inventory.ini` на основі `inventory.example.ini`. Паролі MySQL зберігати в `secrets.yml`, зашифрованому через Ansible Vault.

Файли `inventory.ini` і `secrets.yml` внесено до `.gitignore`.

## З якими проблемами зіткнулася

### Ansible отримував `Permission denied (publickey)`

Під час повторного запуску Ansible не зміг увійти на `dz4-web`. Перевірено підключення вручну з тим самим SSH-ключем. Вхід спрацював після введення парольної фрази, тож завантажено ключ в `ssh-agent` через `ssh-add` і повторено запуск у тому ж терміналі. Після цього Ansible підключився успішно.

### Сертифікат був виданий, а HTTPS ззовні не відкривався

Certbot отримав сертифікат Let’s Encrypt і додав його до конфігурації Nginx. Браузер при цьому показував таймаут. Через `ss` перевірено, що Nginx слухає `443`, а локальний запит із `curl --resolve` отримав відповідь `302` від WordPress. Такий самий запит з навчального VPS не зміг підключитися до порту `443`.

Причина була в Security Group `dz4-web`: у ній був відкритий HTTP, а вхідного правила для HTTPS ще не було.
Додано правило для TCP `443` і перевірено доступ знову. Зовнішній запит до `/wp-admin/` отримав `302` із перенаправленням на сторінку входу WordPress через HTTPS.

<img width="1575" height="565" alt="image" src="https://github.com/user-attachments/assets/bf2673cc-be02-4dc3-b0cc-1178e59e200f" />


### Збереження HTTPS після повторного запуску Ansible

Certbot змінив конфігурацію Nginx безпосередньо на сервері. У плейбуці ще був шаблон лише для HTTP, тому наступне застосування ролі могло замінити конфігурацію і прибрати HTTPS.

Додано в роль `nginx` перевірку наявності сертифіката. Тепер шаблон додає порт `443` і шляхи до файлів Certbot, якщо сертифікат уже є. На новому інстансі роль може спочатку налаштувати HTTP, після чого сертифікат видається окремим кроком через Certbot.

## Запуск та перевірка

Перед запуском підготувати `inventory.ini` та зашифрований файл `secrets.yml`. У каталозі `ansible-aws/` встановити колекції з `requirements.yml`, перевірити підключення до обох EC2 і синтаксис плейбука. Остання команда запускає розгортання.

```
ansible-galaxy collection install -r requirements.yml
ansible -i inventory.ini all -m ansible.builtin.ping
ansible-playbook -i inventory.ini site.yml --syntax-check --ask-vault-pass
ansible-playbook -i inventory.ini site.yml --ask-vault-pass
```

### Перевірка повторного запуску

Після налаштування HTTPS повторно виконати повний запуск `site.yml`. Результат на обох EC2 - `changed=0`, `unreachable=0` і `failed=0`. Повторний запуск завершився без помилок і змін у конфігурації.

```
PLAY RECAP
db01  : ok=12  changed=0  unreachable=0  failed=0  skipped=0  rescued=0  ignored=0
web01 : ok=21  changed=0  unreachable=0  failed=0  skipped=0  rescued=0  ignored=0
```

<img width="1756" height="793" alt="image" src="https://github.com/user-attachments/assets/a14cf3ca-719c-41e4-9aaa-61bfcbfee22b" />

### Запущені контейнери

Вивести список запущених контейнерів на обох EC2.

```
ansible -i inventory.ini all -b -m ansible.builtin.command -a 'docker ps'
```
<img width="1838" height="213" alt="image" src="https://github.com/user-attachments/assets/c9abb11f-e049-4bbd-9427-a293d0aca59b" />

