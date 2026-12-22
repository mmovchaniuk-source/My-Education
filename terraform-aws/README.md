# Розгортання інфраструктури AWS через Terraform та Ansible

За допомогою Terraform створено мережеву інфраструктуру AWS та EC2 з Ubuntu 22.04. Для зберігання Terraform State використано S3.

Після створення інстансу Terraform автоматично запускає Ansible, який встановлює Docker, розгортає WordPress, MySQL і контейнер моніторингу та налаштовує Nginx.

За основу взято ролі з [попереднього завдання з Ansible](../ansible-aws/). Оскільки цього разу використовується один EC2, конфігурацію WordPress і MySQL адаптовано для роботи на одному сервері.

## Схема розгортання

**Браузер → Nginx → WordPress → MySQL**

Для розгортання використано EC2 типу `t3.small` у регіоні `eu-north-1` (Stockholm).

Nginx працює як системна служба та передає запити контейнеру WordPress через `127.0.0.1:8080`. WordPress і MySQL запущено в окремих контейнерах в межах одного Docker Compose проєкту.

Порт MySQL не публікується на хості. Контейнер моніторингу приблизно раз на 30 секунд перевіряє доступність WordPress через Nginx і записує результат у лог.

Terraform та Ansible запускаються з окремого навчального VPS.

<img width="1517" height="904" alt="image" src="https://github.com/user-attachments/assets/fd6b93b9-cc96-494b-bc53-d57daf7ca0c7" />


## Структура проєкту

Конфігурацію Terraform розділено на два окремі каталоги.

- `remote-state-s3/` - створення та налаштування S3 bucket для зберігання Terraform State.
- `project/` - створення мережі, EC2, SSH-ключів, правил доступу та запуск Ansible.

```
terraform-aws/
├── remote-state-s3/
│   ├── main.tf
│   ├── providers.tf
│   └── outputs.tf
├── project/
│   ├── ansible/
│   │   ├── group_vars/
│   │   ├── roles/
│   │   │   ├── docker/
│   │   │   ├── monitoring/
│   │   │   ├── nginx/
│   │   │   └── wordpress/
│   │   ├── playbook.yml
│   │   └── requirements.yml
│   ├── backend.tf
│   ├── data.tf
│   ├── ec2.tf
│   ├── outputs.tf
│   ├── providers.tf
│   ├── provisioning.tf
│   ├── secrets.tf
│   ├── security_group.tf
│   ├── ssh.tf
│   ├── variables.tf
│   └── vpc.tf
├── .gitignore
└── README.md
```

## Зберігання Terraform State

Спочатку в каталозі `remote-state-s3/` створено S3 bucket. Для цієї конфігурації використовується локальний backend, тому її state зберігається на навчальному VPS.

```
cd remote-state-s3/
terraform init
terraform plan
terraform apply
```

У файлі `project/backend.tf` вказано вже створений bucket та шлях до state основного проєкту.

```
terraform {
  backend "s3" {
    bucket       = "<bucket-name>"
    key          = "dev/terraform.tfstate"
    region       = "eu-north-1"
    encrypt      = true
    use_lockfile = true
  }
}
```

Для state увімкнено шифрування та блокування через S3 lockfile.

Після першого застосування конфігурації в bucket з'явився файл `dev/terraform.tfstate`. На цьому етапі проєкт містив лише outputs з назвою проєкту та середовищем. Після створення VPC та інших ресурсів розмір state збільшився.

<img width="1853" height="474" alt="image" src="https://github.com/user-attachments/assets/ed14d7fe-7d22-4c3e-8dcc-65c9e4173f7a" />


## Створення мережі та EC2

Мережеві ресурси описано окремо у файлі `vpc.tf`. Для створення VPC готовий модуль не використовувався.

| Ресурс | Налаштування |
|---|---|
| VPC | `10.0.0.0/16` |
| Public subnet | `10.0.1.0/24` |
| Availability Zone | `eu-north-1a` |
| Internet Gateway | `DevOps-Lab-igw` |
| Route Table | `DevOps-Lab-public-rt` |
| Default route | `0.0.0.0/0` через Internet Gateway |

Для публічної підмережі створено окрему таблицю маршрутизації та прив'язано її через `aws_route_table_association`.

У Security Group доступ до SSH дозволено лише з IP-адреси навчального VPS. Адреса передається через змінну `ssh_allowed_cidr` у файлі `terraform.tfvars`.

Для HTTP та HTTPS додано окремі правила на порти `80` і `443`.

### Налаштування EC2

| Параметр | Значення |
|---|---|
| Name | DevOps-Lab-web |
| Instance type | t3.small |
| OS | Ubuntu 22.04 LTS |
| RAM | 2 GiB |
| Диск | 20 GiB gp3 |
| Шифрування диска | Увімкнено |
| SSH key | ED25519 |

AMI для Ubuntu отримується через `data.aws_ami.ubuntu` у файлі `data.tf`.

SSH-ключ генерується через `tls_private_key`. Публічна частина додається в AWS EC2 Key Pairs, а приватна зберігається локально в `keys/devops-lab.pem` з правами `0600`.

Після створення інстансу Terraform виводить його ID, приватну та публічну IP-адреси і готову команду для підключення через SSH.

```
terraform output
terraform output -raw ssh_command
```

<img width="1274" height="204" alt="image" src="https://github.com/user-attachments/assets/7a2bde38-7d38-4c07-b7be-bdc17f729a7d" />


## Запуск Ansible через Terraform

У файлі `provisioning.tf` створено `null_resource.ansible` з provisioner `local-exec`.

Після створення EC2 Terraform запускає `ansible-playbook` на навчальному VPS. Публічна IP-адреса інстансу передається безпосередньо в команду запуску, тому окремий файл inventory не створюється.

Перед виконанням ролей Ansible очікує доступності SSH, збирає інформацію про систему та перевіряє завершення `cloud-init`.

Плейбук `ansible/playbook.yml` виконує завдання в такому порядку.

1. **Docker.** Роль `docker` додає офіційний APT-репозиторій Docker, встановлює Docker Engine і Compose Plugin та вмикає автозапуск служби.

2. **WordPress і MySQL.** Роль `wordpress` створює каталог `/opt/dz5-wordpress`, формує `.env` із Jinja2-шаблону, копіює Compose-файл і запускає обидва контейнери. Після запуску перевіряється доступність WordPress.

3. **Nginx.** Роль `nginx` встановлює Nginx і формує конфігурацію reverse proxy з шаблону `nginx.conf.j2`. У разі зміни конфігурації handler виконує `nginx -t` і після успішної перевірки перезапускає службу.

4. **Моніторинг.** Роль `monitoring` створює окремий Compose-проєкт у `/opt/dz5-monitoring` та запускає контейнер для HTTP-перевірки WordPress.

### Повторний запуск Ansible та перевірка ідемпотентності

Для `null_resource.ansible` налаштовано три тригери.

- `instance_id` - ID інстансу.
- `public_ip` - публічна IP-адреса.
- `ansible_hash` - контрольна сума файлів Ansible.

Під час виконання завдання знадобилося змінити шаблон конфігурації Nginx. Після редагування `nginx.conf.j2` Terraform виявив зміну `ansible_hash` і запропонував перестворити `null_resource.ansible`.

```text
Plan: 1 to add, 0 to change, 1 to destroy.
```

Після `terraform apply` Ansible оновив конфігурацію Nginx та перезапустив службу. Наступний `terraform plan` завершився з результатом `No changes`.

Додатково перевірено ідемпотентність плейбука. Для цього повторно запущено Ansible без внесення змін до конфігурації.

```bash
terraform apply -replace="null_resource.ansible"
```

Повторний запуск завершився за 44 секунди. Усі 22 завдання виконано успішно, жодних змін на сервері не внесено.

```text
ok=22 changed=0 unreachable=0 failed=0 skipped=0 rescued=0 ignored=0
```

В обох випадках EC2 залишився без змін.

<img width="1824" height="886" alt="Ansible idempotency check" src="https://github.com/user-attachments/assets/77465756-72fb-42df-bb4a-0c2cfd7c932c" />

### Паролі та приватні ключі

Паролі MySQL зберігаються в локальному файлі `ansible/secrets.yml` з правами `0600`. На EC2 файл `.env` формується під час виконання ролі WordPress.

Приватні SSH-ключі, паролі, `terraform.tfvars`, файли state, плани Terraform і каталог `.terraform/` додано до `.gitignore`.

Файли `.terraform.lock.hcl` збережено в репозиторії.

## Керування Terraform State

### Імпорт наявного ресурсу

Для перевірки роботи `terraform import` вручну через AWS Secrets Manager створено тестовий секрет `devops-lab/db-password`.

<img width="1845" height="294" alt="image" src="https://github.com/user-attachments/assets/319ababa-a2dc-4cdc-b316-40e05f7a8019" />

У файлі `secrets.tf` додано опис ресурсу.

```
resource "aws_secretsmanager_secret" "db_password" {
  name        = "devops-lab/db-password"
  description = "Test database credentials for Terraform DZ5"
}
```

Під час першого `terraform plan` Terraform запропонував створити секрет, хоча він уже існував в AWS.

```
Plan: 1 to add, 0 to change, 0 to destroy.
```

На цьому етапі інформація про секрет ще була відсутня у state. Для прив'язки наявного ресурсу використано його ARN.

```
terraform import aws_secretsmanager_secret.db_password '<secret-arn>'
```

Перевірка після імпорту.

```
terraform state list
terraform state show aws_secretsmanager_secret.db_password
terraform plan
```

Перший план після імпорту показав зміну двох параметрів, для яких провайдер використовує стандартні значення.

```
+ force_overwrite_replica_secret = false
+ recovery_window_in_days        = 30
```

Після застосування цих змін повторний план завершився без розбіжностей.

<img width="1762" height="556" alt="image" src="https://github.com/user-attachments/assets/f32cfe64-894d-45db-a534-02cf3f6b29c3" />


### Перейменування ресурсу без перестворення

У `secrets.tf` змінено назву ресурсу з `db_password` на `app_secret`. Значення параметра `name` залишено без змін.

```
resource "aws_secretsmanager_secret" "app_secret" {
  name        = "devops-lab/db-password"
  description = "Test database credentials for Terraform DZ5"
}
```

Після зміни назви в конфігурації Terraform запропонував видалити старий ресурс і створити новий.

```
Plan: 1 to add, 0 to change, 1 to destroy.
```

Щоб зберегти наявний секрет, змінено його адресу у state.

```
terraform state mv \
  aws_secretsmanager_secret.db_password \
  aws_secretsmanager_secret.app_secret
```

Повторно виконано `terraform plan`.

```
No changes. Your infrastructure matches the configuration.
```

Додатково через AWS CLI перевірено ARN, дату створення та дату останньої зміни секрету.

```
aws secretsmanager describe-secret \
  --secret-id devops-lab/db-password \
  --region eu-north-1 \
  --query '{Name:Name,ARN:ARN,CreatedDate:CreatedDate,LastChangedDate:LastChangedDate}' \
  --output table
```

Після перейменування всі значення залишилися незмінними.

<img width="1773" height="731" alt="image" src="https://github.com/user-attachments/assets/1d8284a6-a9ed-4e72-975c-2422a017f17a" />

## З якими проблемами зіткнулася

### Після повторного запуску EC2 змінилася IP-адреса

На час перерви в роботі інстанс було зупинено через AWS Console. Після запуску AWS призначив йому нову публічну IP-адресу, а команда `terraform output` продовжувала повертати попередню.

Для перевірки розбіжностей між state та фактичним станом інфраструктури виконано `terraform plan -refresh-only`.

```
~ public_ip = "13.61.148.101" -> "13.60.204.119"
```

Оновлено Terraform State у режимі `refresh-only`. Після цього в `terraform output` відображалася актуальна IP-адреса та правильна команда для SSH-підключення.

### Ansible повертав Host key verification failed

Після зміни публічної IP-адреси Ansible не зміг підключитися до EC2.

У `known_hosts` на навчальному VPS зберігався ключ сервера для попередньої IP-адреси. Через `ssh-keygen` перевірено fingerprint збереженого ключа та порівняно його з fingerprint під час ручного підключення до нової адреси.

Обидва значення збігалися. Після додавання нового запису до `known_hosts` повторна перевірка через Ansible завершилася успішно.

### WordPress відкривався без CSS

Для перевірки WordPress у браузері використано SSH-тунель через навчальний VPS. Сторінка встановлення відкривалася за адресою `http://127.0.0.1:8888`, однак стилі не завантажувалися.
Через PowerShell перевірено посилання на CSS у відповіді WordPress.
WordPress формував посилання без порту `8888`.
```
http://127.0.0.1/wp-admin/css/install.min.css
```

Під час проксування запиту Nginx передавав заголовок Host без порту. У шаблоні `nginx.conf.j2` змінено передачу заголовка Host, щоб зберігався порт із початкового запиту браузера.
```
proxy_set_header Host $http_host;
```

Після повторного `terraform apply` Ansible оновив конфігурацію Nginx. Сторінка встановлення WordPress почала відкриватися зі стилями.

## Запуск та перевірка

Перед запуском налаштувати AWS CLI, встановити Terraform, Ansible та колекції з `ansible/requirements.yml`.

У каталозі `project/` підготувати `terraform.tfvars` з IP-адресою сервера, з якого виконуватиметься SSH-підключення.

```
ssh_allowed_cidr = "<public-ip>/32"
```

Створити локальний файл `ansible/secrets.yml`.

```
---
db_password: "<mysql-password>"
db_root_password: "<mysql-root-password>"
```

Після створення S3 bucket вказати його назву у `backend.tf`.

```
cd project/
ansible-galaxy collection install -r ansible/requirements.yml

terraform init
terraform fmt -check
terraform validate
terraform plan -out=tfplan
terraform apply tfplan
```

Якщо секрет `devops-lab/db-password` уже існує в AWS, перед застосуванням конфігурації імпортувати його на поточну адресу `aws_secretsmanager_secret.app_secret`.

### Запущені контейнери

Підключитися до EC2 за допомогою команди з `terraform output ssh_command`.

На сервері виконати:

```
sudo docker ps
sudo docker compose ls
```

На момент перевірки запущено три контейнери.

| Контейнер | Образ |
|---|---|
| dz5-wordpress-wordpress-1 | wordpress:php8.3-apache |
| dz5-wordpress-mysql-1 | mysql:8.4 |
| dz5-monitoring-monitoring-1 | curlimages/curl:8.17.0 |

<img width="1830" height="425" alt="image" src="https://github.com/user-attachments/assets/6d03e878-cf88-4327-b7ba-9b1d4fc1efc8" />

### Перевірка Nginx і WordPress

```
sudo nginx -t
systemctl is-active nginx
curl -I http://127.0.0.1/
curl -I http://127.0.0.1:8080/
```

<img width="870" height="405" alt="image" src="https://github.com/user-attachments/assets/f6b6edc9-bb80-4f59-9593-60a850d78906" />

Перевірка конфігурації Nginx завершилася успішно. Служба перебувала в стані `active`.

Запит через Nginx і прямий запит до контейнера WordPress отримали відповідь `302 Found` із перенаправленням на `/wp-admin/install.php`.

### Перевірка Terraform

```
terraform fmt -check
terraform validate
terraform state list
terraform plan
```

Після завершення розгортання та перенесення адреси секрету у state повторний план завершився без змін.

```
No changes. Your infrastructure matches the configuration.
```
