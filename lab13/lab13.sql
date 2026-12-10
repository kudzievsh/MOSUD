\pset pager off
\set ON_ERROR_STOP on

\echo '============================================================'
\echo 'Практическая работа №13. Вариант 3 (студент №13)'
\echo 'Индексы и физический доступ к данным'
\echo 'Таблица: olist.customers; штат/город: RR / boa vista'
\echo '============================================================'

SET search_path TO olist, public;
SET max_parallel_workers_per_gather = 0;
SET jit = off;

-- ============================================================
-- 0. Безопасная очистка только индексов этой практической работы
--
-- Первичный ключ customers не затрагивается. Другие индексы
-- автоматически не удаляются, чтобы не повредить чужую работу.
-- На чистом стенде до опыта должен остаться только PK-индекс.
-- ============================================================
DROP INDEX IF EXISTS olist.idx_lab13_customers_state_city;
DROP INDEX IF EXISTS olist.idx_lab13_customers_state_lower_city;

\echo ''
\echo '0. Индексы customers перед опытом'
SELECT
    indexname,
    indexdef
FROM pg_indexes
WHERE schemaname = 'olist'
  AND tablename = 'customers'
ORDER BY indexname;

-- Обновляем статистику до исходного замера, чтобы планировщик
-- сравнивал варианты на актуальной статистике таблицы.
ANALYZE olist.customers;

-- ============================================================
-- 1. Проверка исходных данных и селективности предикатов
--
-- RR / boa vista выбран потому, что набор мал, но не пуст.
-- SP используется ниже как низкоселективный предикат: он
-- возвращает большую долю customers.
-- ============================================================
\echo ''
\echo '1. Контроль количества строк'
SELECT
    COUNT(*) AS customers_total,
    COUNT(*) FILTER (
        WHERE customer_state = 'RR'
          AND customer_city = 'boa vista'
    ) AS rr_boa_vista_rows,
    COUNT(*) FILTER (
        WHERE customer_state = 'SP'
    ) AS sp_rows
FROM olist.customers;

-- ============================================================
-- 2. План ДО создания вторичного индекса
--
-- Сохраняем из плана:
--   * тип Scan;
--   * actual time и фактическое число rows;
--   * Buffers: shared hit/read;
--   * Planning Time и Execution Time.
-- ============================================================
\echo ''
\echo '2. EXPLAIN ANALYZE BUFFERS ДО индекса'
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    c.customer_id,
    c.customer_unique_id,
    c.customer_zip_code_prefix,
    c.customer_city,
    c.customer_state
FROM olist.customers AS c
WHERE c.customer_state = 'RR'
  AND c.customer_city = 'boa vista';

-- ============================================================
-- 3. Составной B-tree индекс
--
-- customer_state стоит первым: это левый префикс индекса,
-- поэтому индекс пригоден и для запроса только по штату.
-- customer_city уточняет поиск внутри выбранного штата.
-- ============================================================
CREATE INDEX idx_lab13_customers_state_city
    ON olist.customers (customer_state, customer_city);

-- По требованию методички после создания индекса обновляем
-- статистику планировщика.
ANALYZE olist.customers;

\echo ''
\echo '3. EXPLAIN ANALYZE BUFFERS ПОСЛЕ составного индекса'
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    c.customer_id,
    c.customer_unique_id,
    c.customer_zip_code_prefix,
    c.customer_city,
    c.customer_state
FROM olist.customers AS c
WHERE c.customer_state = 'RR'
  AND c.customer_city = 'boa vista';

-- ============================================================
-- 4. Низкая селективность
--
-- Условие по SP возвращает большую часть таблицы. Планировщик
-- вправе отказаться от индекса и выбрать Seq Scan: чтение
-- множества строк через индекс может быть дороже одного
-- последовательного прохода по таблице.
-- ============================================================
\echo ''
\echo '4. Низкоселективный предикат customer_state = SP'
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    c.customer_id,
    c.customer_unique_id,
    c.customer_zip_code_prefix,
    c.customer_city,
    c.customer_state
FROM olist.customers AS c
WHERE c.customer_state = 'SP';

-- ============================================================
-- 5. Размер таблицы и составного индекса
-- ============================================================
\echo ''
\echo '5. Размер таблицы и составного индекса'
SELECT
    pg_size_pretty(pg_relation_size('olist.customers')) AS table_size,
    pg_relation_size('olist.idx_lab13_customers_state_city') AS index_bytes,
    pg_size_pretty(
        pg_relation_size('olist.idx_lab13_customers_state_city')
    ) AS index_size;

-- ============================================================
-- 6. Второй индекс другого вида: функциональный индекс
--
-- Индекс хранит значение lower(customer_city). Он применим,
-- только если в условии запроса слева используется то же
-- выражение lower(customer_city).
-- ============================================================
CREATE INDEX idx_lab13_customers_state_lower_city
    ON olist.customers (customer_state, lower(customer_city));

ANALYZE olist.customers;

\echo ''
\echo '6. EXPLAIN для функционального индекса'
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    c.customer_id,
    c.customer_unique_id,
    c.customer_zip_code_prefix,
    c.customer_city,
    c.customer_state
FROM olist.customers AS c
WHERE c.customer_state = 'RR'
  AND lower(c.customer_city) = lower('BOA VISTA');

\echo ''
\echo '6.1. Размер функционального индекса'
SELECT
    pg_relation_size(
        'olist.idx_lab13_customers_state_lower_city'
    ) AS index_bytes,
    pg_size_pretty(
        pg_relation_size('olist.idx_lab13_customers_state_lower_city')
    ) AS index_size;

-- ============================================================
-- 7. Очистка после опыта
--
-- CREATE INDEX оставлены выше для воспроизводимости, но после
-- полного запуска файла оба тестовых индекса удаляются.
-- ============================================================
DROP INDEX IF EXISTS olist.idx_lab13_customers_state_lower_city;
DROP INDEX IF EXISTS olist.idx_lab13_customers_state_city;

\echo ''
\echo '7. Проверка очистки: должно быть 0 тестовых индексов'
SELECT COUNT(*) AS lab13_indexes_left
FROM pg_indexes
WHERE schemaname = 'olist'
  AND tablename = 'customers'
  AND indexname LIKE 'idx_lab13_%';

\echo ''
\echo '============================================================'
\echo 'Работа №13 завершена.'
\echo 'Перенесите фактические показатели EXPLAIN в lab13/README.md.'
\echo '============================================================'
