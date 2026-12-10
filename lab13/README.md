# Практическая работа №13 — Индексы и физический доступ к данным

**Вариант 3, студент №13. Таблица `olist.customers`.**

## Цель работы

Проверить влияние составного B-tree и функционального индекса на план запроса к `customers`, сравнить `EXPLAIN (ANALYZE, BUFFERS)` до и после индексирования, а также показать случай, когда PostgreSQL может предпочесть последовательное сканирование из-за низкой селективности.

## Запрос варианта

Основной предикат:

```sql
WHERE customer_state = 'RR'
  AND customer_city = 'boa vista'
```

На исходном `olist_customers_dataset.csv` проверены следующие фактические количества:

- всего клиентов — **99 441**;
- `RR / boa vista` — **45** строк;
- `SP` — **41 746** строк.

Пара `RR / boa vista` даёт небольшой, но непустой результат. Условие `customer_state = 'SP'` возвращает большую долю таблицы и используется для опыта с низкой селективностью.

## Созданные индексы

Основной составной B-tree:

```sql
CREATE INDEX idx_lab13_customers_state_city
    ON olist.customers (customer_state, customer_city);
```

`customer_state` стоит первым и образует левый префикс индекса. Поэтому структура пригодна как для поиска по штату и городу, так и для проверки запроса только по штату. `customer_city` уточняет поиск внутри выбранного штата.

Второй индекс — функциональный:

```sql
CREATE INDEX idx_lab13_customers_state_lower_city
    ON olist.customers (customer_state, lower(customer_city));
```

Он проверяется условием `lower(customer_city) = lower('BOA VISTA')`. Без выражения `lower(customer_city)` слева планировщик не может использовать функциональную часть этого индекса для поиска по приведённому значению.

В конце `lab13.sql` оба тестовых индекса удаляются. Первичный ключ и чужие индексы сценарий не затрагивает.

## Фактические результаты `EXPLAIN`

Результаты одного прогона на локальном PostgreSQL под macOS взяты из `lab13-output.txt`. До опыта на таблице был только индекс первичного ключа `pk_customers`. В таблице приведены буферы верхнего узла выполнения. Значение `0` в столбце `Shared read` означает, что план показал только обращения к буферам, уже находившимся в кеше PostgreSQL.

| Замер | Scan / ключевой узел | Estimated rows | Actual rows | Actual time, ms | Shared hit | Shared read | Execution Time, ms |
|---|---|---:|---:|---:|---:|---:|---:|
| До индекса, `RR / boa vista` | `Seq Scan` | 1 | 45 | 0.040..2.716 | 1496 | 0 | 2.719 |
| После `(state, city)` | `Index Scan` | 1 | 45 | 0.009..0.025 | 45 | 2 | 0.032 |
| Низкая селективность, `SP` | `Bitmap Heap Scan` | 41964 | 41746 | 0.726..2.290 | 1451 | 40 | 2.968 |
| Функциональный индекс | `Index Scan` | 1 | 45 | 0.009..0.025 | 45 | 2 | 0.029 |

Размеры измерены во время опыта, до удаления тестовых индексов. Размер таблицы по `pg_relation_size` составил `12 MB`.

| Объект | Байт | `pg_size_pretty` |
|---|---:|---:|
| `idx_lab13_customers_state_city` | 860160 | 840 kB |
| `idx_lab13_customers_state_lower_city` | 860160 | 840 kB |

## Как повторить замеры

На macOS с уже загруженной локальной базой `mosud_olist` из корня репозитория:

```zsh
setopt pipefail
psql -X -v ON_ERROR_STOP=1 -d mosud_olist -f lab13/lab13.sql 2>&1 |
  tee /tmp/lab13-output.txt
```

Из корня репозитория в PowerShell:

```powershell
docker cp .\lab13\lab13.sql mosud-postgres:/tmp/lab13.sql
docker exec mosud-postgres psql -X -v ON_ERROR_STOP=1 -U student -d olist -f /tmp/lab13.sql 2>&1 |
    Tee-Object "$env:TEMP\lab13-output.txt"
```

Для заполнения таблицы по новому запуску взять из четырёх блоков `EXPLAIN`:

1. название главного узла (`Seq Scan`, `Index Scan`, `Bitmap Heap Scan` и т. п.);
2. `rows` из оценки `cost=... rows=...` и из `actual ... rows=...`;
3. диапазон `actual time` главного узла;
4. `Buffers: shared hit=... read=...`;
5. итоговый `Execution Time`;
6. два результата `pg_relation_size` / `pg_size_pretty`.

При повторных запусках указать, какие замеры приведены. Время зависит от состояния кеша и нагрузки. Оставить `enable_seqscan` включённым, чтобы планировщик сам выбрал способ чтения.

## Вывод

Для `RR / boa vista` составной индекс заменил `Seq Scan` на `Index Scan`. Оба запроса вернули 45 строк. Число обращений к общим буферам (`hit + read`) снизилось с 1 496 до 47, а `Execution Time` в этом прогоне сократилось с 2.719 до 0.032 мс. Функциональный индекс поддержал вариант с `lower(customer_city)` и вернул те же 45 строк за 0.029 мс.

Для `SP` подошло около 42% строк. PostgreSQL использовал составной индекс по левому префиксу `customer_state`: `Bitmap Index Scan` собрал адреса строк, затем `Bitmap Heap Scan` посетил 1 450 страниц таблицы. Каждый индекс занял 840 kB. Итоговый счётчик `lab13_indexes_left = 0` подтвердил очистку.

## Безопасное развёртывание БД на другом компьютере

### 1. Получить репозиторий

Для нового каталога:

```powershell
git clone https://github.com/kudzievsh/MOSUD.git
cd .\MOSUD
```

Если репозиторий уже существует, сначала сохранить свои изменения и проверить состояние:

```powershell
git status --short
git pull --ff-only origin master
```

Не применять `git reset --hard` и не удалять локальные файлы с незакоммиченными изменениями.

### 2. Скачать CSV Olist

Официальный источник: [Brazilian E-Commerce Public Dataset by Olist на Kaggle](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce).

Скачать ZIP, распаковать и положить CSV непосредственно в:

```text
MOSUD\data\olist\
```

В каталоге должны находиться:

```text
olist_customers_dataset.csv
olist_geolocation_dataset.csv
olist_order_items_dataset.csv
olist_order_payments_dataset.csv
olist_order_reviews_dataset.csv
olist_orders_dataset.csv
olist_products_dataset.csv
olist_sellers_dataset.csv
product_category_name_translation.csv
```

CSV исключены из Git через `.gitignore`; добавлять их в коммит не нужно.

### 3. Проверить существующий контейнер и данные

```powershell
docker ps -a --filter "name=mosud-postgres"
docker volume ls
docker compose -f .\lab01\docker-compose.yml ps
```

Если `mosud-postgres` уже существует, не удалять его и не выполнять `docker compose down -v`. Команда ниже создаёт отсутствующие объекты или запускает существующие и не удаляет именованный том:

```powershell
docker compose -f .\lab01\docker-compose.yml up -d
```

Проверить, есть ли таблицы в схеме `olist`:

```powershell
docker exec mosud-postgres psql -X -U student -d olist -tAc "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'olist';"
```

Команды первичной загрузки ниже предназначены для случая, когда проверка вернула `0` и внутри контейнера по пути `/data/olist` видны все девять CSV. Скрипт `schema.sql` содержит `DROP TABLE`. Если число таблиц больше нуля, перейдите сразу к `check.sql`.

```powershell
docker cp .\lab01\schema.sql mosud-postgres:/tmp/schema.sql
docker exec mosud-postgres psql -X -1 -v ON_ERROR_STOP=1 -U student -d olist -f /tmp/schema.sql
```

Проверка данных:

```powershell
docker cp .\lab01\check.sql mosud-postgres:/tmp/check.sql
docker exec mosud-postgres psql -X -v ON_ERROR_STOP=1 -U student -d olist -f /tmp/check.sql
```

Если порт `5432` занят другим проектом или имя `mosud-postgres` принадлежит чужому контейнеру, не удалять и не останавливать его без проверки владельца. Сначала посмотреть `docker ps -a`; для отдельного стенда безопаснее изменить только host-port в локальном Compose override, сохранив порт контейнера `5432`.

### 4. Запустить практические работы

```powershell
docker cp .\lab13\lab13.sql mosud-postgres:/tmp/lab13.sql
docker exec mosud-postgres psql -X -v ON_ERROR_STOP=1 -U student -d olist -f /tmp/lab13.sql

docker cp .\lab14\lab14.sql mosud-postgres:/tmp/lab14.sql
docker exec mosud-postgres psql -X -v ON_ERROR_STOP=1 -U student -d olist -f /tmp/lab14.sql
```

## Загрузка `lab13` и `lab14` на GitHub

После копирования папок в корень репозитория:

```powershell
git status --short
git add lab13/lab13.sql lab13/README.md lab14/lab14.sql
git diff --cached --check
git diff --cached --stat
git commit -m "Добавить практические работы 13 и 14"
git pull --rebase origin master
git push origin master
```

Команды не используют `--force` и не затрагивают CSV из `data/olist`.
