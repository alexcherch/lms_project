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
- Docker + Docker Compose — запуск всего проекта одной командой

## Быстрый старт

Требуется установленный Docker с поддержкой `docker compose` (Docker Desktop или Docker Engine + плагин Compose).

1. Создайте файл окружения из шаблона:

   ```bash
   cp .env.example .env
   ```

2. Заполните в `.env` как минимум:

   - `SECRET_KEY` — любой длинный случайный набор символов;
   - `STRIPE_SECRET_KEY` — тестовый ключ Stripe (`sk_test_...`).

   Остальные значения уже настроены под Docker (`DB_HOST=db`, `CELERY_*` → `redis`).

3. Запустите все сервисы:

   ```bash
   docker compose up --build -d
   ```

   При первом запуске собирается образ и применяются миграции. Это может занять несколько минут.

4. Создайте администратора:

   ```bash
   docker compose exec web python manage.py createsuperuser
   ```

5. Загрузите группу модераторов (нужна для прав модератора):

   ```bash
   docker compose exec web python manage.py loaddata users/fixtures/groups.json
   ```

6. Откройте:

   | Адрес | Назначение |
   |---|---|
   | http://localhost:8000/api/docs/ | Swagger UI |
   | http://localhost:8000/api/redoc/ | ReDoc |
   | http://localhost:8000/admin/ | Админка Django |
   | http://localhost:8000/api/schema/ | OpenAPI-схема (YAML) |

## Сервисы

| Сервис | Образ / сборка | Доступ | Тома | Назначение |
|---|---|---|---|---|
| `web` | `build: .` | `8000:8000` | `media_data` | Django-приложение, миграции при старте |
| `db` | `postgres:16-alpine` | `expose: 5432` | `postgres_data` | PostgreSQL |
| `redis` | `redis:7-alpine` | `expose: 6379` | `redis_data` | Брокер Celery, append-only |
| `celery-worker` | `build: .` | без портов | `media_data` | Выполнение фоновых задач |
| `celery-beat` | `build: .` | без портов | — | Планировщик периодических задач |

`db` и `redis` не публикуются наружу — используются только внутри сети Compose (`expose`).
Данные сохраняются в именованных томах `postgres_data`, `redis_data` и `media_data`.
Удаление контейнеров командой `docker compose down` данные **не** удаляет.

## Переменные окружения

Все переменные хранятся в `.env` (не коммитится, см. `.gitignore`). Шаблон — `.env.example`.

| Переменная | Назначение | Пример для Docker |
|---|---|---|
| `SECRET_KEY` | секретный ключ Django | `change-me` |
| `DEBUG` | режим отладки | `True` |
| `TIME_ZONE` | таймзона Django и Celery | `Europe/Moscow` |
| `ALLOWED_HOSTS` | разрешённые хосты через запятую | `localhost,127.0.0.1` |
| `DB_NAME` | имя базы | `lms_db` |
| `DB_USER` | пользователь БД | `lms_user` |
| `DB_PASSWORD` | пароль БД | `change-me` |
| `DB_HOST` | хост БД | `db` |
| `DB_PORT` | порт БД | `5432` |
| `STRIPE_SECRET_KEY` | секретный ключ Stripe | `sk_test_...` |
| `CELERY_BROKER_URL` | брокер Celery | `redis://redis:6379/0` |
| `CELERY_RESULT_BACKEND` | backend результатов | `redis://redis:6379/1` |
| `DEFAULT_FROM_EMAIL` | отправитель писем | `noreply@lms.local` |

## Полезные команды

```bash
# статус и логи
docker compose ps
docker compose logs -f web
docker compose logs -f celery-worker celery-beat

# миграции
docker compose exec web python manage.py migrate
docker compose exec web python manage.py makemigrations

# тесты
docker compose exec web python manage.py test

# Django shell
docker compose exec web python manage.py shell

# остановить контейнеры (данные сохраняются)
docker compose down

# остановить и удалить контейнеры вместе с данными томов
docker compose down -v
```

## Фоновые задачи

- `lms.tasks.send_course_update_email` — письмо подписчикам при обновлении курса
  (не чаще одного раза в 4 часа).
- `users.tasks.deactivate_inactive_users` — ежедневно в 00:00 по `TIME_ZONE`
  блокирует пользователей, не заходивших более 30 дней.

Проверить, что worker видит задачи:

```bash
docker compose logs celery-worker | grep "\[tasks\]" -A 5
```

## Запуск без Docker

Если нужно запустить проект в виртуальном окружении, установите зависимости и измените в `.env`:

```text
DB_HOST=localhost
CELERY_BROKER_URL=redis://localhost:6379/0
CELERY_RESULT_BACKEND=redis://localhost:6379/1
```

PostgreSQL и Redis должны быть запущены локально.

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

## Структура проекта

```text
.
├── config/              # настройки, URL, Celery, OpenAPI
├── lms/                 # курсы, уроки, подписки, задачи
├── users/               # пользователи, платежи, Stripe
├── Dockerfile
├── docker-compose.yml
├── .dockerignore
├── .env.example
├── requirements.txt
└── manage.py
```
