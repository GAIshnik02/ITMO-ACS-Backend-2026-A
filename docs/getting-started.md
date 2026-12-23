# Запуск

## Локальное окружение

Понадобятся Docker Desktop (Linux-контейнеры), Git и PowerShell. Репозиторий содержит `docker-compose.yml` с сервисами приложения, базами и мониторингом.

В корне проекта проверь настройки Compose и доступность образов в используемом Container Registry. При необходимости обнови ссылки на образы или собери их из общего `Dockerfile` с аргументом `SERVICE`. Создай локальный `.env` на основе `.env.example` и задай параметры окружения.

```powershell
docker compose config --quiet
docker compose up -d
docker compose ps
```

После готовности Gateway проверь публичный эндпоинт каталога:

```powershell
Invoke-RestMethod 'http://localhost:8080/api/v1/properties?page=0&size=20'
```

## Облачное окружение

При развёртывании в Yandex Cloud используй HTTPS-адрес текущего Network Load Balancer. В Postman укажи его вместе с `/api/v1` в переменной `baseUrl`. В лабораторной инфраструктуре применялся самоподписанный сертификат Traefik. Облачный адрес изменяется при пересоздании инфраструктуры; текущая документация не требует работающего кластера.

## Запуск документации

В корне репозитория:

```powershell
python -m pip install mkdocs==1.6.1
python -m mkdocs serve -a 127.0.0.1:8000
```

Открой `http://127.0.0.1:8000`. Для сборки статического сайта выполни `python -m mkdocs build --strict`.
