# Лабораторная 10. Нагрузочное тестирование и HPA

Все команды рассчитаны на PowerShell в корне репозитория. Образы `lab-7` используются повторно. Сценарий k6 выполняет публичные GET-запросы списка и фильтрации объектов через внешний балансировщик, Ingress, API Gateway, Property Service и PostgreSQL. Один запрос на итерацию, постепенный разгон и три минуты на целевой нагрузке. Продолжительность прогона около пяти минут.

## 1. Подготовка

Если k6 ещё не установлен, выполни `winget install k6 --source winget` и открой новую консоль. Если Helm отсутствует, выполни `winget install Helm.Helm --source winget`.

```powershell
$env:KUBECONFIG = (Resolve-Path terraform/kubeconfig.yaml).Path
kubectl get nodes
kubectl get pods -n acs
kubectl top pods -n acs
k6 version
helm version
powershell -ExecutionPolicy Bypass -File kubernetes/load-testing/prepare-monitoring.ps1
```

Если Kubernetes API недоступен, в отдельной консоли запусти `kubernetes/connect.ps1` (требуется Terraform) и оставь её открытой.

В отдельной консоли открой доступ к Prometheus и оставь процесс работающим.

```powershell
$env:KUBECONFIG = (Resolve-Path terraform/kubeconfig.yaml).Path
kubectl port-forward -n acs svc/prometheus 9090:9090
```

Открой [Prometheus targets](http://localhost:9090/targets), проверь три цели `cadvisor` со статусом UP. [Grafana](http://localhost:3000/d/lab10-load/) должна показать узлы и поды. Если Grafana недоступна, в отдельной консоли выполни `kubectl port-forward -n acs svc/grafana 3000:3000` с тем же KUBECONFIG. После обновления ConfigMap появление дашборда может занять пару минут.

## 2. Исходная нагрузка

В основной консоли задай URL действующего балансировщика (замени адрес, если кластер пересоздавался), целевой RPS и параметры экспорта. Проверь наличие объектов через Postman, если требуются измерения на заполненной базе. Сохрани одинаковое состояние данных для трёх тестов.

```powershell
$env:BASE_URL = 'https://89.169.153.99'
$env:INSECURE_TLS = 'true'
$env:RATE = '120'
$env:K6_PROMETHEUS_RW_SERVER_URL = 'http://127.0.0.1:9090/api/v1/write'
$env:K6_PROMETHEUS_RW_TREND_STATS = 'p(95),p(99),avg'
$env:K6_PROMETHEUS_RW_STALE_MARKERS = 'true'
$env:K6_SUMMARY_TREND_STATS = 'avg,min,med,max,p(95),p(99)'
New-Item -ItemType Directory -Force kubernetes/load-testing/results | Out-Null
kubectl get deployments -n acs api-gateway property-service
kubectl get hpa -n acs
$testid = 'baseline-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
Get-Date
k6 run -o experimental-prometheus-rw --tag "testid=$testid" kubernetes/load-testing/properties.js | Tee-Object "kubernetes/load-testing/results/$testid.txt"
Get-Date
```

В Grafana выбери `Test run`, соответствующий `$testid`, и диапазон фактического прогона. Сохрани скриншоты latency, RPS, ошибок, CPU/RAM узлов и подов, CPU throttling. Запиши значения в таблицу ниже. Порог k6 p95 < 1 с, доля HTTP-ошибок < 1%, без пропущенных итераций. Если цель по нагрузке не достигнута из-за dropped iterations, учти это при сравнении.

## 3. HPA

Укажи kubeconfig в текущей консоли и получи существующие параметры релиза. Если секрет `yandex-registry` ещё действителен, используй его при масштабировании.

```powershell
$env:KUBECONFIG = (Resolve-Path terraform/kubeconfig.yaml).Path
kubectl get nodes
$release = helm get values acs-app -n acs -o json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or !$release.registry -or !$release.imageTag) { throw 'Cannot read Helm release values' }
$registry = $release.registry
$imageTag = $release.imageTag
helm upgrade acs-app kubernetes/app -n acs --reset-values --set-string "registry=$registry" --set-string "imageTag=$imageTag" -f kubernetes/app/values-hpa.yaml --wait --timeout 5m
kubectl get hpa -n acs
```

Если при создании подов возникает `ImagePullBackOff` из-за истёкшего токена реестра, обнови секрет. IAM-токен должен успешно получиться до выполнения остальных команд.

```powershell
$iamToken = yc iam create-token
if (!$iamToken -or $LASTEXITCODE -ne 0) { throw 'YC IAM token unavailable' }
kubectl create secret docker-registry yandex-registry -n acs --docker-server=cr.yandex --docker-username=iam "--docker-password=$iamToken" --dry-run=client -o yaml | kubectl apply -f -
Remove-Variable iamToken
```

В отдельной консоли наблюдай за HPA `kubectl get hpa -n acs -w`. В основной после стабилизации подов запусти тест с прежним RATE.

```powershell
$testid = 'hpa-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
Get-Date
k6 run -o experimental-prometheus-rw --tag "testid=$testid" kubernetes/load-testing/properties.js | Tee-Object "kubernetes/load-testing/results/$testid.txt"
Get-Date
kubectl get hpa -n acs
kubectl top pods -n acs
```

HPA настраивается для двух нагружаемых сервисов на 1–3 реплики, целевая средняя загрузка CPU 60% от request. Если реплики не растут и нагрузку можно увеличить, повтори исходный и HPA тесты с одинаковым повышенным RATE. Для возврата к исходному состоянию выполни Helm upgrade с теми же аргументами `--reset-values`, `registry`, `imageTag`, без файлов `values-hpa.yaml` и `values-tuned.yaml`.

## 4. Тюнинг ресурсов

По итогам первых двух тестов оба сервиса масштабировались до трёх реплик. При запуске новых подов наблюдался CPU throttling до 90–100%, затем он снижался практически до нуля. CPU узлов достигал 53%, память 42%. В `values-tuned.yaml` увеличены CPU limits до 1500m, CPU requests Gateway до 150m и Property до 250m, memory request Property до 512Mi с учётом наблюдаемого working set около 400 MiB. Memory limits сохранены на уровне 768Mi. Минимум HPA увеличен до двух реплик каждого сервиса, максимум остался три. Это должно уменьшить задержку при разогреве и масштабировании, при этом увеличит потребление ресурсов в простое. Третий тест проверяет совокупный эффект настройки ресурсов и минимального числа реплик.

Выполни:

```powershell
helm upgrade acs-app kubernetes/app -n acs --reset-values --set-string "registry=$registry" --set-string "imageTag=$imageTag" -f kubernetes/app/values-hpa.yaml -f kubernetes/app/values-tuned.yaml --wait --timeout 5m
kubectl get hpa -n acs
kubectl get pods -n acs
kubectl rollout status deployment/api-gateway -n acs --timeout=300s
kubectl rollout status deployment/property-service -n acs --timeout=300s
$testid = 'tuned-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
Get-Date
k6 run -o experimental-prometheus-rw --tag "testid=$testid" kubernetes/load-testing/properties.js | Tee-Object "kubernetes/load-testing/results/$testid.txt"
Get-Date
kubectl get hpa -n acs
kubectl top pods -n acs
```

## 5. Результаты для отчёта

| Метрика | Без HPA | HPA | HPA + тюнинг |
|---|---:|---:|---:|
| Целевой RPS на плато | 120 | 120 | 120 |
| Средний фактический RPS за прогон | 91,86 | 93,14 | 93,08 |
| Среднее время ответа, мс | 332,56 | 188,20 | 163,74 |
| p95, мс | 1070,73 | 247,58 | 199,84 |
| p99, мс | 1320 | 1404 | 240,47 |
| Ошибки HTTP, % (по числу запросов) | 0,007 | 0,039 | 0,021 |
| Пропущенные итерации | 401 | 35 | 3 |
| Доля пропущенных итераций | 1,43% | 0,125% | 0,011% |
| Максимум выделенных k6 VU | 120 | 75 | 43 |
| Настройка числа реплик Gateway / Property | 1 / 1 | 1–3 / 1–3 | 2–3 / 2–3 |

Прогоны `baseline-20261218-232903`, `hpa-20261218-234504`, `tuned-20261218-235429` выполнялись в одном облачном кластере с одинаковым профилем нагрузки. Средний RPS включает разгон и завершение теста. На плато последний прогон удерживал около 120 запросов в секунду.

### Анализ Grafana

- Исходная конфигурация. При достижении целевого RPS задержка p95 превысила секунду, а CPU throttling Property Service достиг 46,7%. Gateway потреблял до 0,262 CPU, его максимальный throttling составил 4,52%. Загрузка CPU узлов оставалась ниже 45%, память — около 30–39%. Узким местом стал CPU Property Service при установленной квоте 1 ядро.
- С HPA. Оба сервиса увеличили число реплик с одной до трёх. При старте новых подов наблюдались пики throttling и задержки, затем показатели снижались. Максимальная загрузка CPU узлов составила около 53%, памяти — 42%. p95 сократился на 77%, число пропущенных итераций — на 91%. p99 остался высоким из-за отдельных медленных ответов.
- После тюнинга. На временном интервале третьего прогона задержки обоих эндпоинтов стабилизировались около 200 мс по p95. CPU узлов на плато оставался примерно в пределах 25–45%, память — около 35–42%. После кратких пиков при старте подов throttling снизился практически до нуля. Дашборд `Observed application pods` временно показывал до шести подов на сервис в интервале, включающем обновление Deployment. Эта метрика cAdvisor может учитывать поды разных ревизий, поэтому фактическое число реплик HPA следует проверять командой `kubectl get hpa -n acs`.

### Вывод

Автомасштабирование и настройка ресурсов уменьшили среднее время ответа на 50,8%, p95 на 81,3%, p99 на 81,8% и число пропущенных итераций на 99,3% относительно исходной конфигурации. При этом сохранился запас CPU и памяти кластера. Цена повышения минимального числа реплик с одной до двух — дополнительные резервируемые ресурсы и более высокое потребление в простое. Третий тест измеряет совокупный эффект HPA и тюнинга requests/limits, поэтому вклад каждого отдельного изменения не определён.

Во всех трёх прогонах доля HTTP-ошибок оставалась ниже 1%. В третьем прогоне выполнены пороги задержки и успешности запросов, однако строгий порог `dropped_iterations == 0` не выполнен из-за трёх пропущенных итераций. Результаты относятся к публичным операциям чтения списка и фильтрации объектов; производительность операций записи и остальных микросервисов отдельно не измерялась.
