# LMS API

API системы обучения на Django REST Framework: курсы, уроки, подписки, платежи через Stripe,
фоновые задачи Celery и документация OpenAPI.

## Стек

- Python 3.13, Django 6.1, Django REST Framework
- PostgreSQL — основная база данных
- Redis — брокер и backend результатов Celery
- Celery + Celery Beat — фоновые задачи и расписание
- Stripe — приём платежей
- drf-spectacular — Swagger/ReDoc
- Gunicorn + Nginx — production-запуск
- Docker + Docker Compose — локальный и production-запуск
- GitHub Actions — CI/CD: тесты, линт, сборка образа, деплой по SSH

## Локальная разработка

1. Создайте файл окружения:

   ```bash
   cp .env.template .env
   ```

2. Заполните `SECRET_KEY` и `STRIPE_SECRET_KEY`. Для dev-режима оставьте `DEBUG=True`.

3. Запустите все сервисы одной командой:

   ```bash
   docker compose up --build -d
   ```

   Команда поднимает `db`, `redis`, `web` (Gunicorn), `celery-worker`, `celery-beat` и `nginx`.
   Наружу опубликован только Nginx на порту `8080`, база и Redis доступны лишь внутри сети Compose.

4. Создайте администратора и загрузите группу модераторов:

   ```bash
   docker compose exec web python manage.py createsuperuser
   docker compose exec web python manage.py loaddata users/fixtures/groups.json
   ```

5. Откройте:

   | Адрес | Назначение |
   |---|---|
   | http://localhost:8080/api/docs/ | Swagger UI |
   | http://localhost:8080/api/redoc/ | ReDoc |
   | http://localhost:8080/admin/ | Админка Django |
   | http://localhost:8080/health/ | Healthcheck |

Dev-стек повторяет production: `web` работает под Gunicorn, статику и media раздаёт Nginx,
миграции и `collectstatic` выполняются при старте контейнера.

### Запуск без Docker

В `.env` укажите `DB_HOST=localhost` и `CELERY_*` → `localhost`, запустите PostgreSQL и Redis, затем:

```bash
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
python manage.py migrate
python manage.py runserver
```

Celery запускается отдельными процессами:

```bash
celery -A config worker --loglevel=info
celery -A config beat --loglevel=info
```

## Production: Docker + Gunicorn + Nginx

### Архитектура

```text
Интернет → nginx :80 → web:8000 (Gunicorn) → PostgreSQL / Redis
                                      ↘ celery-worker / celery-beat
```

- Наружу опубликован только `nginx:80`.
- `db` и `redis` доступны только внутри сети Compose через `expose`.
- `web`, `celery-worker` и `celery-beat` работают на одном образе.
- Данные сохраняются в томах `postgres_data`, `redis_data`, `static_data`, `media_data`.
- Контейнеры имеют `restart: unless-stopped`; Docker включён в автозапуск.

### 1. Подготовка сервера

Требуется VPS с Ubuntu и SSH-доступом по ключу. На сервере:

```bash
# скопируйте скрипт на сервер
scp deploy/setup-server.sh <user>@<server>:/tmp/setup-server.sh

# выполните от root
ssh <user>@<server> "sudo bash /tmp/setup-server.sh"
```

Скрипт:

- устанавливает Docker и Compose, если их нет;
- включает Docker в автозапуск;
- добавляет пользователя в группу `docker`;
- создаёт `/opt/lms` и `/opt/lms/deploy`;
- открывает в UFW только 22, 80 и 443.

После этого перелогиньтесь по SSH, чтобы применилась группа `docker`.

Проверка SSH и firewall:

```bash
sudo sshd -T | grep -E 'passwordauthentication|permitrootlogin'
sudo ufw status
```

Ожидается: вход по паролю запрещён, root — только по ключу, открыты 22/80/443.

### 2. GitHub Secrets

В репозитории: **Settings → Secrets and variables → Actions**.

| Secret | Назначение | Пример |
|---|---|---|
| `SSH_HOST` | IP или домен сервера | `203.0.113.10` |
| `SSH_USER` | пользователь для деплоя | `deploy` |
| `SSH_PORT` | SSH-порт | `22` |
| `SSH_PRIVATE_KEY` | приватный ключ деплоя (ed25519) | содержимое файла ключа |
| `PROD_ENV_FILE` | полное содержимое production `.env` | см. ниже |
| `GHCR_TOKEN` | PAT с правом `read:packages` для скачивания образа | `ghp_...` |

`PROD_ENV_FILE` — это многострочный секрет. Пример:

```dotenv
SECRET_KEY=<длинная случайная строка>
DEBUG=False
TIME_ZONE=Europe/Moscow
ALLOWED_HOSTS=203.0.113.10,localhost,127.0.0.1
CSRF_TRUSTED_ORIGINS=http://203.0.113.10
DB_NAME=lms_db
DB_USER=lms_user
DB_PASSWORD=<сильный пароль>
DB_HOST=db
DB_PORT=5432
STRIPE_SECRET_KEY=sk_test_...
CELERY_BROKER_URL=redis://redis:6379/0
CELERY_RESULT_BACKEND=redis://redis:6379/1
DEFAULT_FROM_EMAIL=noreply@example.com
GUNICORN_WORKERS=3
```

`PROD_ENV_FILE` не хранится в репозитории: CI записывает его на сервер в `/opt/lms/.env`
с правами `600` при каждом деплое.

### 3. Первый деплой

1. Запушьте изменения в `main`.
2. GitHub Actions выполнит цепочку:

   | Этап | Что делает |
   |---|---|
   | `test` | поднимает PostgreSQL и Redis, применяет миграции, запускает тесты |
   | `lint` | `black --check`, `isort --check-only`, `manage.py check` |
   | `build` | собирает Docker-образ и публикует в GHCR с тегами `sha` и `latest` |
   | `deploy` | копирует compose/nginx и `.env`, скачивает образ, применяет миграции, перезапускает контейнеры, проверяет `/health/` |

3. Проверьте:

   ```bash
   curl http://<server>/health/
   curl -I http://<server>/api/docs/
   ```

   Ожидается `200` и `{"status": "ok"}`.

При падении тестов или линта следующие этапы не запускаются.

### 4. Ручной деплой

Если нужно развернуть без GitHub Actions:

```bash
cd /opt/lms
export IMAGE_TAG=<commit-sha>
docker compose -f docker-compose.prod.yml pull
docker compose -f docker-compose.prod.yml run --rm web python manage.py migrate --noinput
docker compose -f docker-compose.prod.yml up -d --remove-orphans
curl -fsS http://127.0.0.1/health/
```

### 5. Автоперезапуск и логи

```bash
docker compose -f docker-compose.prod.yml ps
docker compose -f docker-compose.prod.yml logs -f web
docker compose -f docker-compose.prod.yml logs -f celery-worker celery-beat
docker compose -f docker-compose.prod.yml logs -f nginx

# проверить автоперезапуск
docker kill lms-prod-web-1
docker compose -f docker-compose.prod.yml ps
```

Docker включён в автозапуск, контейнеры поднимаются после перезагрузки сервера.

### 6. Откат

Образы хранятся с тегом commit SHA. Откат:

```bash
cd /opt/lms
export IMAGE_TAG=<предыдущий-sha>
docker compose -f docker-compose.prod.yml pull
docker compose -f docker-compose.prod.yml up -d --remove-orphans
```

### 7. HTTPS (опционально)

Сейчас приложение доступно по HTTP. Для HTTPS:

1. Направьте домен на IP сервера.
2. Установите Certbot и получите сертификат.
3. Добавьте в `deploy/nginx.conf` `listen 443 ssl`, пути к сертификатам и редирект с 80 на 443.
4. В `PROD_ENV_FILE` укажите `ALLOWED_HOSTS=<домен>` и `CSRF_TRUSTED_ORIGINS=https://<домен>`.

## CI/CD

Workflow разделены на два файла:

- `.github/workflows/ci.yml` — `test → lint → build`, запускается на PR в `main`/`develop`, на push в остальные ветки и вручную.
- `.github/workflows/cd.yml` — полный pipeline `test → lint → build → deploy`, запускается на push в `main`/`develop` и вручную.

Как это работает:

- На PR выполняются только `test`, `lint` и `build` (сборка Docker-образа без публикации) — деплой в PR не запускается и не отображается как пропущенный.
- На push в `main` или `develop` запускается CD: те же тесты и линт, затем сборка и публикация образа в GHCR, затем деплой на сервер.
- Если тесты или линт падают, образ не публикуется и деплой не запускается.
- Деплой можно запустить вручную: **Actions → CD → Run workflow** (для `main` или `develop`).
- Production-деплой защищён окружением GitHub `production`.

## Переменные окружения

Все переменные описаны в `.env.template`. Файлы `.env` и `.env.*` не коммитятся.

| Переменная | Назначение |
|---|---|
| `SECRET_KEY` | секретный ключ Django |
| `DEBUG` | режим отладки (`False` в production) |
| `TIME_ZONE` | таймзона Django и Celery |
| `ALLOWED_HOSTS` | разрешённые хосты через запятую |
| `CSRF_TRUSTED_ORIGINS` | доверенные origin для CSRF |
| `DB_NAME`, `DB_USER`, `DB_PASSWORD` | параметры PostgreSQL |
| `DB_HOST`, `DB_PORT` | адрес PostgreSQL (`db` в Docker) |
| `STRIPE_SECRET_KEY` | секретный ключ Stripe |
| `CELERY_BROKER_URL`, `CELERY_RESULT_BACKEND` | Redis для Celery |
| `DEFAULT_FROM_EMAIL` | отправитель писем |
| `GUNICORN_WORKERS` | число процессов Gunicorn |

## Полезные команды

```bash
# dev
docker compose up --build -d
docker compose exec web python manage.py test
docker compose down

# production
docker compose -f docker-compose.prod.yml ps
docker compose -f docker-compose.prod.yml logs -f web
docker compose -f docker-compose.prod.yml down
```

## Структура проекта

```text
.
├── .github/workflows/ci.yml      # CI: тесты, линт, сборка
├── .github/workflows/cd.yml      # CD: деплой на сервер
├── config/                       # настройки, URL, Celery, healthcheck
├── deploy/
│   ├── nginx.conf                # reverse proxy и статика
│   └── setup-server.sh           # подготовка VPS
├── lms/                          # курсы, уроки, подписки, задачи
├── users/                        # пользователи, платежи, Stripe
├── Dockerfile
├── docker-compose.yml            # dev
├── docker-compose.prod.yml       # production
├── .env.template
├── pyproject.toml
├── requirements.txt
└── manage.py
```
