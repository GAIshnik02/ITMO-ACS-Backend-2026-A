# Архитектура

Путь запроса: клиент → API Gateway → Spring Cloud LoadBalancer / Eureka → бизнес-сервис. Внутренние REST-вызовы выполняются через OpenFeign. Kafka используется для асинхронного обмена событиями.

| Компонент | Назначение | База данных |
| --- | --- | --- |
| API Gateway | Маршрутизация HTTP-запросов | — |
| Eureka Server | Регистрация и обнаружение экземпляров | — |
| Auth Service | Регистрация, вход, JWT, профили | `auth_db` |
| Property Service | Каталог, фильтры, изображения, рейтинг | `property_db` |
| Booking Service | Создание и управление бронированиями | `booking_db` |
| Payment Service | Создание и проведение платежей | `payment_db` |
| Chat Service | Чаты и сообщения | `chat_db` |
| Reviews Service | Отзывы и оценки | `reviews_db` |

Payment Service публикует `payment.status.updated`, которое обрабатывает Booking Service. Reviews Service публикует `property.rating.updated`, которое обрабатывает Property Service.

Облачное развёртывание использовало K3s на трёх ВМ Yandex Cloud, Traefik и Network Load Balancer, PostgreSQL Master–Slave с Patroni, три брокера Kafka KRaft. За мониторинг отвечают Prometheus, Grafana, Node Exporter, Blackbox Exporter, Alloy и Loki. Внешние запросы проходят через `/api`.
