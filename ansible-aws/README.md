# WordPress на AWS через Ansible
Автоматизувала розгортання WordPress на двох AWS EC2 з Ubuntu 22.04. На вебсервері працюють WordPress, Nginx і контейнер моніторингу, а MySQL розгорнуто окремо. Конфігурацію обох серверів застосовує Ansible через site.yml.

## Схема розгортання

```
    Plan["Ansible · site.yml"]
    Web["dz4-web · WordPress, Nginx, моніторинг"]
    DB["dz4-db · MySQL"]

    Plan -->|"Docker і вебстек"| Web
    Plan -->|"Docker і MySQL"| DB
    Web -->|"Підключення до MySQL · TCP 3306"| DB
```

Запит із браузера приймає Nginx на `dz4-web`. Він передає запит WordPress через `127.0.0.1:8080`. WordPress підключається до MySQL за приватною IP-адресою `dz4-db` на порту `3306`. У цій схемі джерелом для вхідного правила MySQL має бути Security Group вебінстансу.

A-запис `wp.aelil.pp.ua` у Route 53 спрямовує браузер на публічну IPv4-адресу `dz4-web`.


## Що автоматизувала

`site.yml` спочатку встановлює Docker Engine і Compose Plugin на обох EC2. Потім запускає MySQL на `dz4-db` і чекає, поки база виконає запит з автентифікацією. Після цього на `dz4-web` перевіряється доступність MySQL, запускається WordPress, налаштовується Nginx і стартує контейнер моніторингу.

- **`docker`** додає репозиторій Docker, встановлює пакети й вмикає автозапуск служби.
- **`wordpress`** містить окремі завдання для бази й сайту. На `db` плейбук запускає `tasks/database.yml`, а на `web` — `tasks/main.yml`. Налаштування підключення формуються з Jinja2-шаблонів.
- **`nginx`** формує конфігурацію reverse proxy з `nginx.conf.j2`. Якщо файл змінився, handler перевіряє конфігурацію через `nginx -t` і перезапускає Nginx.
- **`monitoring`** запускає контейнер, який кожні 30 секунд робить HTTP-запит до WordPress через локальний Nginx і записує результат у лог.

Окремі частини плейбука можна запускати за тегами. Наприклад, `--limit web --tags nginx` застосовує роль Nginx до групи `web`.

Паролі MySQL зберігаються в локальному `secrets.yml`, зашифрованому через Ansible Vault. Робочий інвентар і файл Vault додані до `.gitignore`. У репозиторії є `inventory.example.ini` із прикладом конфігурації.

## З якими проблемами зіткнулася

### Ansible отримував `Permission denied (publickey)`

Під час повторного запуску Ansible не зміг увійти на `dz4-web`. Я перевірила підключення вручну з тим самим SSH-ключем. Вхід спрацював після введення парольної фрази, тож я завантажила ключ в `ssh-agent` через `ssh-add` і повторила запуск у тому ж терміналі. Після цього Ansible підключився успішно.

### Сертифікат був виданий, а HTTPS ззовні не відкривався

Certbot отримав сертифікат Let’s Encrypt і додав його до конфігурації Nginx. Браузер при цьому показував таймаут. Через `ss` я перевірила, що Nginx слухає `443`, а локальний запит із `curl --resolve` отримав відповідь `302` від WordPress. Такий самий запит з навчального VPS не зміг підключитися до порту `443`.

Причина була в Security Group `dz4-web`: у ній був відкритий HTTP, а вхідного правила для HTTPS ще не було. Я додала правило для TCP `443` і перевірила доступ знову. Зовнішній запит до `/wp-admin/` отримав `302` із перенаправленням на сторінку входу WordPress через HTTPS.


### Як зберегла HTTPS після повторного запуску Ansible

Certbot змінив конфігурацію Nginx безпосередньо на сервері. У плейбуці ще був шаблон лише для HTTP, тому наступне застосування ролі могло замінити конфігурацію і прибрати HTTPS.

Я додала в роль `nginx` перевірку наявності сертифіката. Тепер шаблон додає порт `443` і шляхи до файлів Certbot, якщо сертифікат уже є. На новому інстансі роль може спочатку налаштувати HTTP, після чого сертифікат видається окремим кроком через Certbot.

## Як запускала і перевіряла

На навчальному VPS встановила колекції з `requirements.yml`, підготувала інвентар і створила зашифрований `secrets.yml`. Перед розгортанням перевірила підключення Ansible до обох EC2 та синтаксис `site.yml`.

```bash
ansible-galaxy collection install -r requirements.yml
ansible -i inventory.ini all -m ansible.builtin.ping
ansible-playbook -i inventory.ini site.yml --syntax-check --ask-vault-pass
ansible-playbook -i inventory.ini site.yml --ask-vault-pass
```

Після налаштування HTTPS повторно запустила повний плейбук. На обох інстансах `changed=0`, `unreachable=0` і `failed=0`. Це підтвердило, що повторний запуск не вніс змін у вже налаштований стек.

```text
PLAY RECAP
db01  : ok=12  changed=0  unreachable=0  failed=0  skipped=0  rescued=0  ignored=0
web01 : ok=21  changed=0  unreachable=0  failed=0  skipped=0  rescued=0  ignored=0
```

### Запущені контейнери

```bash
ansible -i inventory.ini all -b -m ansible.builtin.command -a 'docker ps'
```

