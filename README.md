# zima-nut

NUT в Docker для ИБП **Hikvision DS-UPS2000** на **ZimaOS**. Контейнер корректно выключает ZimaBoard, когда пропадает сеть.

Встроенная защита ZimaOS работает только с драйвером `usbhid-ups`. В DS-UPS2000 стоит USB-мост Richcomm `0925:1234`, ему нужен `nutdrv_qx` с сабдрайвером `armac` ([NUT #3132](https://github.com/networkupstools/nut/issues/3132)).

Что делает контейнер:

- выключает Зиму после 5 минут на батарее или раньше, если батарея разрядилась (LB);
- перед выключением даёт ИБП команду: снять питание с розеток через 2 минуты и подать снова, когда вернётся сеть. Так Зима загрузится сама.

Зима: `user@<zima-address>` (Tailscale). Папка на Зиме: `/DATA/AppData/zima-nut`.

## Установка

Делай шаги по порядку. После каждого написано, что должно получиться. Если вышло иначе, остановись и сохрани вывод.

### 1. Браузер

1. Открой https://<zima-address>/
2. Settings → General → Power loss protection (UPS) → **Off**.
3. Settings → Developer Mode (в некоторых версиях: Settings → General → Developer Mode) → SSH Access → **On**.

### 2. Mac: забрать репозиторий и отправить файлы на Зиму

```sh
gh repo clone morgunovtech/zima-nut ~/zima-nut
cd ~/zima-nut
./ship.sh
```

`ship.sh` упаковывает файлы и отправляет их через `scp`, поэтому спросит пароль от ZimaOS (при первом подключении сначала ответь `yes`).

Должно получиться: `copied to user@<zima-address>:~/zima-nut.tar.gz`.

- `Connection refused` — на Зиме не включён SSH (шаг 1).
- `Operation timed out` — на Mac или на Зиме выключен Tailscale.

Войди на Зиму:

```sh
ssh user@<zima-address>
```

### 3. Зима: распаковать и стать root

```sh
sudo mkdir -p /DATA/AppData/zima-nut
sudo tar xzf ~/zima-nut.tar.gz -C /DATA/AppData/zima-nut
sudo -i
cd /DATA/AppData/zima-nut
[ -f settings.env ] || cp settings.example.env settings.env
ls
```

`sudo` спросит тот же пароль от ZimaOS.

Должно получиться: приглашение заканчивается на `#`, а `ls` показывает
`Dockerfile  entrypoint.sh  host-poweroff.sh  probe.sh  settings.env  settings.example.env  start.sh  upssched-cmd.sh`.

Все команды ниже выполняются в этой папке, от root.

### 4. Видит ли Зима ИБП

```sh
for d in /sys/bus/usb/devices/*; do [ -f "$d/idVendor" ] && echo "$(cat "$d/idVendor"):$(cat "$d/idProduct") $(cat "$d/manufacturer" 2>/dev/null) / $(cat "$d/product" 2>/dev/null)"; done
```

Должна быть строка, начинающаяся на `0925:1234`, например `0925:1234 RICHCOMM / UPS USB Mon V2.0`.

- Строки `0925:1234` нет: вставь кабель в другой USB-порт Зимы и повтори команду.
- В строке `V1.4`: эта ревизия, скорее всего, работает через `richcomm-svc` (см. «Если ИБП не ответил»).

### 5. Собрать образ (1–3 минуты)

```sh
docker build -t zima-nut:local .
```

Должно закончиться на `naming to docker.io/library/zima-nut:local` или `Successfully tagged zima-nut:local`.

### 6. Проверить, отвечает ли ИБП (до 4 минут)

```sh
docker run --rm --privileged -v /dev/bus/usb:/dev/bus/usb --entrypoint probe.sh zima-nut:local
```

Должно получиться: строки `battery.charge`, `input.voltage`, `ups.status: OL`, а в конце `>> WORKS: UPS_SUBDRIVER=armac`.

Если в конце `>> WORKS: UPS_SUBDRIVER=armac UPS_PROTOCOL=megatec`, выполни:

```sh
sed -i 's/^UPS_PROTOCOL=.*/UPS_PROTOCOL=megatec/' settings.env
```

Если в конце `!! no subdriver of this NUT build answered`, иди в раздел «Если ИБП не ответил».

### 7. Пробный режим

```sh
./start.sh
sleep 60
docker exec zima-nut upsc hikvision@127.0.0.1
```

Должно получиться: среди строк есть `ups.status: OL` и `input.voltage: 2xx.x`. Строка `Init SSL without certificate database` безвредна.

Если вместо этого ошибка, смотри `docker logs zima-nut | tail -40`.

### 8. Пробная авария (Зима НЕ выключится)

```sh
sed -i 's/^ONBATT_SHUTDOWN_AFTER=.*/ONBATT_SHUTDOWN_AFTER=30/' settings.env
./start.sh
docker logs -f zima-nut
```

Выдерни вилку ИБП из розетки. В течение минуты в логе должны появиться по порядку:

1. `mains lost, on battery; shutdown in 30s unless mains returns`
2. `on battery for 30s: asking upsmon for a forced shutdown`
3. `DRY_RUN=1: would send shutdown.return to hikvision …`
4. `DRY_RUN=1: host poweroff command is reachable through nsenter`

Верни вилку и нажми `Ctrl+C`. Пока вилка выдернута, цикл повторяется — так и должно быть.

Если вместо строки 4 написано `NOT reachable`, дальше не иди: контейнер не может выключить эту ZimaOS.

### 9. Умеет ли ИБП выключить и снова включить розетки

Зима выключится по-настоящему. Сначала отключи внешние диски.

```sh
docker exec zima-nut sh -c 'upscmd -u local -p "$(cat /etc/nut/local.pw)" hikvision@127.0.0.1 shutdown.return'
```

Ответ должен быть `OK`. Сразу после него выполни:

```sh
poweroff
```

Что должно произойти:

- примерно через 2 минуты после команды ИБП снимет питание с розеток;
- примерно через 3 минуты после этого подаст его снова, и Зима загрузится сама.

Проверь с Mac через 3 минуты после того, как питание вернулось:

```sh
ssh user@<zima-address>
sudo -i
docker ps
```

Должно получиться: `zima-nut … Up`.

Если что-то пошло не так:

- ИБП не снял питание с розеток: переподключи блок питания Зимы, войди на неё (`ssh user@<zima-address>`, затем `sudo -i`) и выполни
  `sed -i 's/^UPS_RETURN=.*/UPS_RETURN=0/' /DATA/AppData/zima-nut/settings.env`.
- Снял, но не подал за 5 минут: включи ИБП кнопкой и выполни ту же команду.
- Подал, но Зима не загрузилась: в BIOS (клавиша `Del` при загрузке, нужны монитор и клавиатура) найди пункт восстановления после потери питания (Restore AC Power Loss / State After G3) и поставь **Power On**, не Last State. Названия пунктов на ZimaBoard не проверены.

### 10. Боевой режим

```sh
cd /DATA/AppData/zima-nut
sed -i 's/^ONBATT_SHUTDOWN_AFTER=.*/ONBATT_SHUTDOWN_AFTER=300/; s/^DRY_RUN=.*/DRY_RUN=0/' settings.env
./start.sh
sleep 60
docker logs zima-nut | head -5
docker exec zima-nut upsc hikvision@127.0.0.1 ups.status
```

Должно получиться: в начале лога **нет** строки `DRY_RUN=1`, статус `OL`.

### 11. Финальная проверка (внешние диски отключены)

1. Выдерни вилку ИБП.
2. Через 5 минут Зима выключится, ещё примерно через 2 минуты ИБП снимет питание с розеток.
3. Верни вилку: примерно через 3 минуты Зима загрузится.
4. Проверь `docker ps` и подключи диски обратно.

## Если ИБП не ответил на шаге 6

1. Полный перебор сабдрайверов, до 20 минут:

   ```sh
   docker run --rm --privileged -v /dev/bus/usb:/dev/bus/usb --entrypoint probe.sh zima-nut:local all
   ```

   Если какой-то сработал (`>> WORKS: UPS_SUBDRIVER=…`), впиши его имя в `UPS_SUBDRIVER=` в `settings.env`.

2. Если не сработал ни один, следующий кандидат — `richcomm-svc` (ревизия моста `V1.4`). Этот сабдрайвер есть только в `master` NUT ([PR #3565](https://github.com/networkupstools/nut/pull/3565)), в релизе он будет начиная с 2.8.6. Для него нужен образ с NUT, собранным из исходников; это следующая задача в этом репозитории.

## Обновление

Новая версия из репозитория.

На Mac:

```sh
cd ~/zima-nut && git pull && ./ship.sh
```

На Зиме:

```sh
sudo tar xzf ~/zima-nut.tar.gz -C /DATA/AppData/zima-nut
sudo -i
cd /DATA/AppData/zima-nut
docker build -t zima-nut:local .
./start.sh
```

`settings.env` при обновлении не трогается: в архиве его нет.

После каждого обновления ZimaOS повтори шаг 8. Временно поставь `DRY_RUN=1` и `ONBATT_SHUTDOWN_AFTER=30`, проверь, затем верни `0` и `300`.

## Мониторинг

`upsd` слушает порт 3493 на Зиме. PeaNUT из магазина ZimaOS или интеграция NUT в Home Assistant подключаются к нему так: адрес `<zima-address>`, порт `3493`, имя ИБП `hikvision`.

Чтобы другая машина тоже выключалась от этого ИБП, задай `NUT_SECONDARY_PASSWORD` в `settings.env` и подключайся пользователем `monuser`.

## Что проект создаёт снаружи

| Что | Где | Как убрать |
|---|---|---|
| Docker-образ `zima-nut:local` | ZimaBoard | `docker rmi zima-nut:local` |
| Контейнер `zima-nut` (`--privileged --pid host`, порт 3493, `restart unless-stopped`) | ZimaBoard | `docker rm -f zima-nut` |
| Файлы и `settings.env` | ZimaBoard, `/DATA/AppData/zima-nut` | `rm -rf /DATA/AppData/zima-nut` |
| Встроенная защита ZimaOS выключена | Settings → General → Power loss protection | включить обратно, если ИБП сменится на HID-совместимый |
