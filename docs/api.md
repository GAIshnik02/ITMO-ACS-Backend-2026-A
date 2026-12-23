# REST API

Описание API хранится в [OpenAPI 3.0.1 (YAML)](assets/openapi.yaml). В нём определены 34 операции, сгруппированные по функциональным областям, модели данных, параметры, ответы и JWT Bearer-аутентификация.

[Открыть Swagger UI](swagger/index.html) для просмотра спецификации, схем и примеров. Swagger UI загружает JavaScript и CSS из CDN; при выполнении запросов необходимо иметь доступ к действующему Gateway. Для локального браузерного запроса может потребоваться CORS на Gateway.

## Авторизация

Регистрация `POST /auth/register` и вход `POST /auth/login` возвращают `accessToken` и `refreshToken`. Для защищённых операций передавай заголовок `Authorization: Bearer <accessToken>`. Для обновления access token используй `POST /auth/refresh`.

| Раздел | Основные операции |
| --- | --- |
| Authentication | `/auth/register`, `/auth/login`, `/auth/refresh`, `/auth/logout` |
| Users | `/users/me`, `/users/me/{user_id}` |
| Properties | `/properties`, `/properties/filter`, `/properties/{id}`, изображения и служебные операции |
| Bookings | `/properties/{propertyId}/bookings`, изменение статуса бронирования |
| Payments | `/properties/{propertyId}/bookings/{bookingId}/payments`, оплата |
| Chats | `/chats`, `/chats/new`, `/chats/{chatId}` |
| Reviews | `/properties/{propertyId}/reviews`, удаление отзыва |

Все пути указаны относительно базового адреса `/api/v1`. Методы, коды ответов, ограничения и структуры запросов представлены в OpenAPI. Выполняй операции записи на тестовом окружении, используя тестовые объекты и учётные записи.
