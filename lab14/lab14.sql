\pset pager off
\set ON_ERROR_STOP on

\echo '============================================================'
\echo 'Практическая работа №14. Вариант 3 (студент №13)'
\echo 'EXPLAIN ANALYZE и оптимизация запросов'
\echo 'JOIN + DISTINCT против EXISTS / полусоединения'
\echo '============================================================'

SET search_path TO olist, public;
SET max_parallel_workers_per_gather = 0;
SET jit = off;

-- ============================================================
-- Постановка задачи
--
-- Найти клиентов, у которых есть хотя бы один заказ.
-- Возвращаются только столбцы customers.
--
-- Исходная форма соединяет customers -> orders, а затем делает
-- лишний LEFT JOIN к order_items. LEFT JOIN сохраняет заказы без
-- позиций, но остальные строки размножает по позициям заказа.
-- DISTINCT затем вынужден устранять появившиеся дубликаты.
-- ============================================================

ANALYZE olist.customers;
ANALYZE olist.orders;
ANALYZE olist.order_items;

\echo ''
\echo '0. Контроль исходных объёмов'
SELECT
    (SELECT COUNT(*) FROM olist.customers) AS customers_rows,
    (SELECT COUNT(*) FROM olist.orders) AS orders_rows,
    (SELECT COUNT(*) FROM olist.order_items) AS order_item_rows,
    (
        SELECT COUNT(DISTINCT oi.order_id)
        FROM olist.order_items AS oi
    ) AS orders_with_items;

-- ============================================================
-- 1. Неэффективный запрос: лишнее размножение + DISTINCT
--
-- В плане нужно найти самый дорогой участок: обычно это узел,
-- связанный с соединением полного набора и устранением дублей
-- (HashAggregate, Unique или Sort + Unique — точный выбор делает
-- планировщик). Сохраняем estimated rows, actual rows, buffers
-- и итоговый Execution Time.
-- ============================================================
\echo ''
\echo '1. Неэффективная форма: JOIN + DISTINCT'
EXPLAIN (ANALYZE, BUFFERS)
SELECT DISTINCT
    c.customer_id,
    c.customer_unique_id,
    c.customer_zip_code_prefix,
    c.customer_city,
    c.customer_state
FROM olist.customers AS c
JOIN olist.orders AS o
    ON o.customer_id = c.customer_id
LEFT JOIN olist.order_items AS oi
    ON oi.order_id = o.order_id;

-- ============================================================
-- 2. Оптимизированный запрос: EXISTS
--
-- EXISTS выражает полусоединение: для каждой строки customers
-- важен только факт существования подходящей строки справа.
-- Результат содержит строку клиента не более одного раза,
-- поэтому DISTINCT больше не нужен.
--
-- Идея реляционной алгебры:
-- вместо построения большого промежуточного JOIN и последующего
-- удаления дублей выполняется полусоединение customers ⋉ orders.
-- Это уменьшает промежуточное отношение как можно раньше.
-- ============================================================
\echo ''
\echo '2. Оптимизированная форма: EXISTS / полусоединение'
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    c.customer_id,
    c.customer_unique_id,
    c.customer_zip_code_prefix,
    c.customer_city,
    c.customer_state
FROM olist.customers AS c
WHERE EXISTS (
    SELECT 1
    FROM olist.orders AS o
    WHERE o.customer_id = c.customer_id
);

-- ============================================================
-- 3. Метрики объёма промежуточных и итоговых отношений
--
-- joined_rows показывает число строк до DISTINCT.
-- duplicates_removed — сколько строк породил JOIN сверх результата.
-- ============================================================
\echo ''
\echo '3. Метрики промежуточного отношения'
WITH
joined_rows AS (
    SELECT c.customer_id
    FROM olist.customers AS c
    JOIN olist.orders AS o
        ON o.customer_id = c.customer_id
    LEFT JOIN olist.order_items AS oi
        ON oi.order_id = o.order_id
),
bad_query AS (
    SELECT DISTINCT customer_id
    FROM joined_rows
),
optimized_query AS (
    SELECT c.customer_id
    FROM olist.customers AS c
    WHERE EXISTS (
        SELECT 1
        FROM olist.orders AS o
        WHERE o.customer_id = c.customer_id
    )
)
SELECT
    (SELECT COUNT(*) FROM joined_rows) AS joined_rows_before_distinct,
    (SELECT COUNT(*) FROM bad_query) AS bad_result_rows,
    (SELECT COUNT(*) FROM joined_rows)
        - (SELECT COUNT(*) FROM bad_query) AS duplicates_removed,
    (SELECT COUNT(*) FROM optimized_query) AS optimized_result_rows;

-- ============================================================
-- 4. Доказательство эквивалентности через EXCEPT в обе стороны
--
-- Обе проверки должны вернуть 0 строк. EXCEPT использует все
-- выводимые столбцы, а не только customer_id.
-- ============================================================
\echo ''
\echo '4.1. Исходный запрос EXCEPT оптимизированный: ожидается 0 строк'
WITH
bad_query AS (
    SELECT DISTINCT
        c.customer_id,
        c.customer_unique_id,
        c.customer_zip_code_prefix,
        c.customer_city,
        c.customer_state
    FROM olist.customers AS c
    JOIN olist.orders AS o
        ON o.customer_id = c.customer_id
    LEFT JOIN olist.order_items AS oi
        ON oi.order_id = o.order_id
),
optimized_query AS (
    SELECT
        c.customer_id,
        c.customer_unique_id,
        c.customer_zip_code_prefix,
        c.customer_city,
        c.customer_state
    FROM olist.customers AS c
    WHERE EXISTS (
        SELECT 1
        FROM olist.orders AS o
        WHERE o.customer_id = c.customer_id
    )
)
SELECT * FROM bad_query
EXCEPT
SELECT * FROM optimized_query;

\echo ''
\echo '4.2. Оптимизированный запрос EXCEPT исходный: ожидается 0 строк'
WITH
bad_query AS (
    SELECT DISTINCT
        c.customer_id,
        c.customer_unique_id,
        c.customer_zip_code_prefix,
        c.customer_city,
        c.customer_state
    FROM olist.customers AS c
    JOIN olist.orders AS o
        ON o.customer_id = c.customer_id
    LEFT JOIN olist.order_items AS oi
        ON oi.order_id = o.order_id
),
optimized_query AS (
    SELECT
        c.customer_id,
        c.customer_unique_id,
        c.customer_zip_code_prefix,
        c.customer_city,
        c.customer_state
    FROM olist.customers AS c
    WHERE EXISTS (
        SELECT 1
        FROM olist.orders AS o
        WHERE o.customer_id = c.customer_id
    )
)
SELECT * FROM optimized_query
EXCEPT
SELECT * FROM bad_query;

-- ============================================================
-- 5. Компактная итоговая проверка равенства
-- ============================================================
\echo ''
\echo '5. Число различий в обе стороны: оба значения должны быть 0'
WITH
bad_query AS (
    SELECT DISTINCT
        c.customer_id,
        c.customer_unique_id,
        c.customer_zip_code_prefix,
        c.customer_city,
        c.customer_state
    FROM olist.customers AS c
    JOIN olist.orders AS o
        ON o.customer_id = c.customer_id
    LEFT JOIN olist.order_items AS oi
        ON oi.order_id = o.order_id
),
optimized_query AS (
    SELECT
        c.customer_id,
        c.customer_unique_id,
        c.customer_zip_code_prefix,
        c.customer_city,
        c.customer_state
    FROM olist.customers AS c
    WHERE EXISTS (
        SELECT 1
        FROM olist.orders AS o
        WHERE o.customer_id = c.customer_id
    )
)
SELECT
    (
        SELECT COUNT(*)
        FROM (
            SELECT * FROM bad_query
            EXCEPT
            SELECT * FROM optimized_query
        ) AS bad_minus_optimized
    ) AS bad_minus_optimized_rows,
    (
        SELECT COUNT(*)
        FROM (
            SELECT * FROM optimized_query
            EXCEPT
            SELECT * FROM bad_query
        ) AS optimized_minus_bad
    ) AS optimized_minus_bad_rows;

-- ============================================================
-- Фактические результаты прогона на локальном PostgreSQL (macOS)
--
-- JOIN + DISTINCT: Execution Time 125.919 мс.
--   Hash Join перед Sort: оценка 112650 строк, факт 113425.
--   Unique: оценка и факт 99441 строка. Удалено 13984 повтора.
--   Sort использовал external merge (Disk: 10704 kB).
--   Верхний узел: shared hit=5656, temp read=3237, written=3240.
--
-- EXISTS: Execution Time 20.743 мс.
--   Hash Semi Join: оценка и факт 99441 строка.
--   Верхний узел: shared hit=3336. Чтения и записи временных
--   буферов в плане не показаны.
--
-- EXCEPT в обоих направлениях вернул 0 строк. Запись клиента
-- сохраняется и при наличии заказа без позиций.
--
-- Вывод
--
-- В исходном плане дорогостоящий участок Sort -> Unique
-- сортирует 113425 строк с использованием диска, затем удаляет
-- дубликаты. Хеш-соединения тоже обращаются к временным блокам.
-- Полусоединение проверяет существование заказа и выдаёт каждую
-- подходящую строку customers один раз. Из плана исчезли чтение
-- order_items, сортировка и Unique. За счёт этого число попаданий
-- в общие буферы снизилось на 2320, а время выполнения в этом
-- прогоне сократилось примерно в 6.1 раза.
-- ============================================================
\echo ''
\echo '============================================================'
\echo 'Работа №14 завершена.'
\echo 'Проверьте: обе EXCEPT-проверки пусты, оба счётчика различий = 0.'
\echo 'Сравните узлы планов, rows, Buffers и Execution Time.'
\echo '============================================================'
