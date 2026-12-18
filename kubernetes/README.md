# Lab 7. Облачное развёртывание ITMO ACS

## Что будет создано

Terraform создаёт Container Registry, сеть VPC, три подсети, три виртуальные машины в зонах `ru-central1-a`, `ru-central1-d`, `ru-central1-e`, security group и внешний Network Load Balancer. Cloud-init автоматически запускает кластер K3s с тремя server/worker-узлами и встроенным etcd. Управляющий API Kubernetes доступен через SSH-туннель.

После установки K3s скрипт развёртывает PostgreSQL 16 (Master–Slave с Patroni), Kafka KRaft (3 брокера, RF=3 и ISR=2), восемь Spring-компонентов и существующий мониторинг. PostgreSQL создаёт шесть БД и пользовательские секреты автоматически. Для приложения используется одна реплика каждого Deployment.

Для недолгой лабораторной используется namespace `acs`, оператор PostgreSQL предоставляет единый адрес записи `acs-postgres:5432`, а K3s local-path сохраняет PVC на SSD-дисках виртуальных машин. Доступ к API обеспечивают NLB и Traefik. Такой вариант отличается от ДЗ7 способом размещения управляющей плоскости, хранилища и точки подключения PostgreSQL. Для быстрого показа дополнительный Cloud DNS, Object Storage и резервное копирование не разворачиваются. После удаления ВМ данные PostgreSQL, Kafka и мониторинга удаляются вместе с их дисками. Registry можно сохранить для следующей лабораторной CI/CD.

## 1. Что нужно сделать в Yandex Cloud

- Войти в [консоль Yandex Cloud](https://console.yandex.cloud/) и убедиться, что платёжный аккаунт активен и привязан к облаку с оставшимся грантом/балансом.
- Создать отдельный каталог (например `lab-7`) в этом облаке. Под своим аккаунтом иметь роль `editor` на каталог либо роль с эквивалентными правами на Compute Cloud, VPC, Network Load Balancer и Container Registry.
- Записать `cloud_id` и `folder_id`. Их можно получить также после `yc init` командой `yc config list`.
- Проверить в квотах возможность создать три ВМ (по 4 vCPU, 8 ГБ RAM и 50 ГБ SSD в каждой из зон A, D, E), один сетевой балансировщик и четыре публичных IPv4-адреса. В консоли можно поставить бюджетное уведомление на 1500–2000 ₽.

Если доступно меньше 12 vCPU, можно задать `node_cores = 2` в `terraform.tfvars` (6 vCPU суммарно, прежние 24 ГБ памяти). При таком размере узлов запуск Java-сервисов и Kafka может занять больше времени.

Registry, виртуальные машины, сеть и балансировщик создаст Terraform. Ручное создание этих ресурсов не требуется. Уведомление о бюджете само по себе не останавливает облачные ресурсы.

## 2. Подготовить Windows

Установить [Yandex Cloud CLI](https://yandex.cloud/ru/docs/cli/quickstart), [Terraform](https://yandex.cloud/ru/docs/terraform/quickstart), [Helm](https://helm.sh/docs/intro/install/), Docker Desktop с Linux-контейнерами, `kubectl` и OpenSSH Client. Команды ниже выполняются в PowerShell из корня репозитория.

Авторизоваться локально и получить параметры облака.

```powershell
yc init
yc config list
$env:YC_TOKEN = yc iam create-token
```

Если `terraform init` недоступен напрямую, использовать [официальное зеркало Terraform-провайдеров Yandex Cloud](https://yandex.cloud/ru/docs/terraform/quickstart) через подготовленный пример CLI-конфигурации.

```powershell
$env:TF_CLI_CONFIG_FILE = (Resolve-Path terraform/terraform.rc.example).Path
```

Конфигурация провайдера использует `YC_TOKEN` из окружения. Токен в файлы проекта не записывается.

Если SSH-ключ ещё отсутствует, создать его (существующий файл не перезаписывать).

```powershell
ssh-keygen -t ed25519
```

Определить свой публичный IPv4 для доступа к SSH и Postman. В `terraform.tfvars` использовать этот адрес с маской `/32`.

```powershell
Invoke-RestMethod https://api.ipify.org
Copy-Item terraform/terraform.tfvars.example terraform/terraform.tfvars
```

Заполнить скопированный файл. `ssh_public_key_path` указывает на `.pub`, при стандартном размещении оставляется исходное значение. `admin_cidr` — публичный IPv4 текущего подключения. При смене подключения обновить его через Terraform.

## 3. Создать только Registry и собрать образы

Этап выполняется до запуска платных виртуальных машин.

```powershell
terraform -chdir=terraform init
terraform -chdir=terraform validate
terraform -chdir=terraform plan -var="deploy_cluster=false"
terraform -chdir=terraform apply -var="deploy_cluster=false"
terraform -chdir=terraform output -raw registry_url

./kubernetes/publish-images.ps1 -ImageTag lab-7
```

Скрипт создаёт восемь образов на базе общего Dockerfile и загружает их в новый Registry. Docker Desktop должен быть запущен. Сборка может занять время, зато на этом этапе расходуется только стоимость хранения образов, а ВМ ещё отсутствуют.

При повторной сборке после изменений кода выбрать новый тег (например `lab-7-v2`) и передать тот же тег в `deploy.ps1`, чтобы Kubernetes обновил Deployment.

## 4. Поднять инфраструктуру

Запускать непосредственно перед демонстрацией, когда все образы загружены. Перед каждой новой сессией Terraform обновлять IAM-токен.

```powershell
$env:YC_TOKEN = yc iam create-token
terraform -chdir=terraform plan
terraform -chdir=terraform apply
terraform -chdir=terraform output
```

В выводе появятся `bootstrap_ip`, `node_public_ips` и `api_url`. Ожидаемая стоимость трёх ВМ с дисками и NLB составляет порядка 25–30 ₽/час при небольшом объёме трафика. На точную сумму влияют тарифы, объём данных, публичные IP и настройки ВМ. Проверять фактическое потребление в биллинге Yandex Cloud.

## 5. Подключиться к Kubernetes и развернуть приложение

В отдельном окне PowerShell запустить SSH-туннель и оставить его открытым. При подключении проверить SSH fingerprint новой ВМ и подтвердить ключ, если он соответствует только что созданному серверу.

```powershell
./kubernetes/connect.ps1
```

Скрипт дожидается окончания cloud-init первого сервера и сохраняет отдельный `terraform/kubeconfig.yaml`. API кластера доступен по локальному адресу `127.0.0.1:16443`. Порт Kubernetes не открывается в интернет.

В другом окне PowerShell из корня репозитория запустить развёртывание.

```powershell
./kubernetes/deploy.ps1 -ImageTag lab-7
```

Скрипт дожидается регистрации трёх узлов, получает свежий IAM-токен для скачивания закрытых образов Registry, создаёт секреты, запускает оператор PostgreSQL, обе реплики PostgreSQL и три брокера Kafka. После готовности данных устанавливает Helm chart приложения и мониторинг. При повторном запуске сохраняет существующие JWT, Kafka Cluster ID и пароль Grafana. Токен Registry ограничен сроком действия IAM-токена, поэтому для более длительной работы потребуется повторный запуск скрипта или отдельный pull-аккаунт в следующей лабораторной.

## 6. Проверить работу перед Postman

```powershell
$env:KUBECONFIG = (Resolve-Path terraform/kubeconfig.yaml).Path
kubectl get nodes -o wide
kubectl get pods -n acs -o wide
kubectl get svc -n acs
kubectl get pvc -n acs
kubectl get postgresql -n acs
kubectl get pods -n acs -l application=spilo --show-labels
kubectl exec -n acs kafka-0 -- /opt/kafka/bin/kafka-topics.sh --bootstrap-server kafka:9092 --describe
terraform -chdir=terraform output -raw api_url
```

Открыть в Postman `https://<адрес-из-api_url>/api/v1/auth/register` и другие свои запросы. Для лабораторной используется стандартный самоподписанный сертификат Traefik, поэтому для данного тестового адреса потребуется отключить проверку сертификата в Postman либо предоставить доверенный сертификат.

После готовности Pod может пройти ещё около минуты, пока регистрации сервисов обновятся в Eureka и Gateway получит их адреса.

Grafana доступна через временный port-forward в отдельном терминале.

```powershell
$env:KUBECONFIG = (Resolve-Path terraform/kubeconfig.yaml).Path
kubectl port-forward -n acs svc/grafana 3000:3000
```

В браузере открыть `http://localhost:3000`, имя `admin`. Пароль Grafana получить из созданного Secret локально.

```powershell
$encoded = kubectl get secret acs-secrets -n acs -o 'jsonpath={.data.grafana-password}'
[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encoded))
```

На демонстрации достаточно показать три узла, готовые Pod, записи в Grafana и успешные запросы Postman. Проверки с намеренным отключением узлов не требуются.

Масштабирование в дальнейшем выполняется изменением числа реплик Deployment. Например, `kubectl scale -n acs deployment/property-service --replicas=2` создаст второй экземпляр. Eureka и Spring Cloud LoadBalancer постепенно включат его в обработку запросов. При управлении через Helm число реплик можно задать в `services.property-service.replicas`.

## 7. Остановить расходы после демонстрации

Убедиться, что сделаны нужные скриншоты и сохранены материалы лабораторной. Закрыть SSH-туннель. Затем удалить только вычислительную инфраструктуру, сохранив Registry для CI/CD.

```powershell
$env:YC_TOKEN = yc iam create-token
terraform -chdir=terraform plan -var="deploy_cluster=false"
terraform -chdir=terraform apply -var="deploy_cluster=false"
terraform -chdir=terraform state list
```

После завершения должен остаться `yandex_container_registry.lab`. В Compute Cloud и Network Load Balancer проверить отсутствие ресурсов с префиксом `acs-lab7`. Registry продолжит занимать тарифицируемое хранилище; объём можно проверить в консоли Container Registry. Для следующего запуска снова выполнить `terraform apply` и `connect.ps1`, так как кластер и его данные создаются заново.

## Диагностика запуска

```powershell
kubectl get events -n acs --sort-by=.lastTimestamp
kubectl logs -n acs deployment/api-gateway
kubectl describe pod -n acs <pod-name>
kubectl logs -n acs kafka-0
kubectl logs -n acs acs-postgres-0
```

При проблемах cloud-init можно подключиться к нужной ВМ через SSH и посмотреть `sudo cat /var/log/cloud-init-output.log` и `sudo journalctl -u k3s --no-pager -n 100`. При ошибке ImagePullBackOff проверить образ и свежесть IAM-токена, затем повторно запустить `deploy.ps1`.

Токен Terraform, локальный state, kubeconfig и SSH-ключ содержат сведения для доступа к облаку. Файлы с секретами исключены из Git. Исходные манифесты и инструкции подходят для следующей лабораторной, где Registry и Helm chart можно использовать из CI/CD.

Файл блокировки Terraform создан для Windows (`windows_amd64`). Для будущего запуска Terraform в Linux CI/CD следует добавить хеши провайдеров для `linux_amd64` командой `terraform providers lock -platform=windows_amd64 -platform=linux_amd64` (при необходимости с параметром `-net-mirror=https://terraform-mirror.yandexcloud.net`).
