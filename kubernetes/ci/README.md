# CI/CD приложения в Yandex Cloud Kubernetes (hw-8)

GitHub Actions автоматически выполняет тесты Gradle восьми Spring Boot компонентов (Java 23), используя временную PostgreSQL и Kafka на GitHub-hosted runner. После успешных тестов собираются и публикуются восемь Docker-образов в существующий Yandex Container Registry. Тег каждого образа равен SHA коммита. Последний job выполняется на self-hosted Linux runner внутри существующего кластера K3s, обновляет registry pull secret свежим IAM-токеном, делает Helm upgrade с настройками HPA и ресурсов из третьего нагрузочного теста, проверяет Pod и делает HTTP smoke test через API Gateway. При неуспешном Helm rollout используется `--atomic` (откат Helm). Неуспешный smoke test помечает workflow как failed.

## 1. Секреты GitHub

Открой GitHub → Settings → Secrets and variables → Actions → Repository secrets.

| Название | Значение |
|---|---|
| `YC_REGISTRY_ID` | `crppqj9m5l6903a1t8sv` (только ID, без `cr.yandex/`) |
| `YC_SA_JSON_CREDENTIALS` | Существующий полный JSON авторизованного ключа сервисного аккаунта `github-action` (`ajeb5ellke4cjmacd5io`). Если он действителен, оставь прежнее значение. |

У сервисного аккаунта должна быть роль `container-registry.images.pusher` в новом Registry или его каталоге. В Yandex Cloud открой Container Registry → нужный реестр → Права доступа, проверь принадлежность роли аккаунту `github-action`. Остальные три прежних секрета `DEPLOY_HOST`, `DEPLOY_USER`, `DEPLOY_SSH_KEY` могут оставаться в репозитории для старого workflow. Новый пайплайн использует уже установленный runner в частной сети K3s, новые секреты для SSH или kubeconfig не нужны.

## 2. Подготовить self-hosted runner

Используй существующую ВМ `acs-lab7-a`. В PowerShell в корне проекта:

```powershell
$bootstrap = terraform '-chdir=terraform' output -raw bootstrap_ip
scp -i "$HOME/.ssh/id_ed25519" kubernetes/ci/prepare-runner.sh kubernetes/ci/runner-rbac.yaml "ubuntu@${bootstrap}:/tmp/"
ssh -i "$HOME/.ssh/id_ed25519" "ubuntu@$bootstrap"
```

Если Terraform отсутствует в PATH, возьми публичный IPv4 ВМ `acs-lab7-a` в консоли Yandex Cloud и задай `$bootstrap` вручную строкой в кавычках, например `$bootstrap = '51.250.80.47'`. Затем выполни команды `scp` и `ssh` выше.

В SSH-консоли Ubuntu выполни:

```bash
sed -i 's/\r$//' /tmp/prepare-runner.sh
bash /tmp/prepare-runner.sh
sudo -iu acs-runner
```

Скрипт создаёт отдельного пользователя ОС без sudo, ServiceAccount `github-deployer` с Role для namespace `acs` и kubeconfig `/home/acs-runner/.kube/config` с краткоживущим токеном (запрашивается на 24 часа). Он проверяет доступ к Deployment. При истечении токена снова выполни `bash /tmp/prepare-runner.sh` от `ubuntu`; переустанавливать runner не нужно.

Открой GitHub → Settings → Actions → Runners → New self-hosted runner → Linux → x64. Выполни команды **Download** в SSH-консоли от пользователя `acs-runner`, затем выполни показанную GitHub команду `./config.sh --url ... --token ...`, добавив `--labels acs-k3s --name acs-k3s --unattended`. Токен регистрации выдаёт сам GitHub, он нужен один раз. Например, форма команды выглядит так:

```bash
./config.sh --url <URL_ТВОЕГО_РЕПОЗИТОРИЯ> --token <ТОКЕН_ИЗ_GITHUB> --labels acs-k3s --name acs-k3s --unattended
```

Вместо запуска `./run.sh` можно сразу установить runner как сервис. Выйди из оболочки пользователя `acs-runner` и выполни от обычного пользователя `ubuntu`:

```bash
exit
sudo bash -c 'cd /home/acs-runner/actions-runner && ./svc.sh install acs-runner && ./svc.sh start && ./svc.sh status'
```

На странице Runners должен появиться `acs-k3s` со статусом Idle и метками `self-hosted`, `Linux`, `X64`, `acs-k3s`. Для self-hosted runner используется приватный репозиторий либо доверенные workflow с ограниченным доступом на запись. CD workflow выполняется только для `hw-8`; развёртывание из pull request не запускается. [Документация GitHub](https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners/add-runners).

## 3. Запустить пайплайн

В PowerShell в проекте проверь текущую ветку (`hw-8`), добавь CI/CD файлы и отправь коммит:

```powershell
git branch --show-current
git add .github/workflows/ci-cd.yml kubernetes/ci
git commit -m "Add CI/CD pipeline for Kubernetes"
git push -u origin hw-8
```

Push в `hw-8` автоматически запускает workflow `CI/CD to Yandex Cloud K3s`. В GitHub Actions дождись завершения всех jobs Test, Build and publish и Deploy. Подробные JUnit XML доступны в artifacts тестовых jobs. При ошибке в тестах сборка/загрузка образов не начинается. При ошибке сборки хотя бы одного образа стадия развёртывания не начинается.

## 4. Проверка результата в облаке

В PowerShell при работающем Kubernetes SSH-туннеле:

```powershell
$env:KUBECONFIG = (Resolve-Path terraform/kubeconfig.yaml).Path
helm history acs-app -n acs
kubectl get deployments -n acs -o 'custom-columns=NAME:.metadata.name,IMAGE:.spec.template.spec.containers[0].image,READY:.status.readyReplicas'
kubectl get hpa -n acs
kubectl get pods -n acs -o wide
```

У восьми Deployment должен отображаться новый тег SHA коммита. В GitHub Actions сохрани скриншот всех зелёных stages и лог строки `Smoke test passed`. В Postman повтори GET `https://89.169.153.99/api/v1/properties?page=0&size=20`. При демонстрации сохрани скриншоты Deployment и успешно пройденного workflow. Следующий push с изменением кода создаст новые образы с другим SHA и автоматически обновит рабочий релиз.

Workflow CI/CD использует уже развёрнутый кластер и существующие базы, Kafka, Ingress и мониторинг. После завершения демонстрации runner можно остановить командой `sudo bash -c 'cd /home/acs-runner/actions-runner && ./svc.sh stop'` и снять с регистрации в GitHub, прежде чем удалять ВМ Terraform. Registry сохраняется для хранения образов.
