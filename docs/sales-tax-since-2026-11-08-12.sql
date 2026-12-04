-- ============================================================
-- 2026-11-08 12:00（日本時間）以降の注文の売上と消費税
--
-- 読むだけです。何も変えません。上から順に実行してください。
--
-- 数え方
--   ・対象は created_at が 2026-11-08 12:00 JST 以降の注文（予約・店頭販売とも）
--   ・売上に入れるのは order_status = 'confirmed' かつ payment_status = 'paid'
--     （キャンセル・未入金・返金済み・決済途中の仮注文は入れない）
--   ・提供区分は「今の」dining_style。当日カウンターで切り替えたものは
--     切り替え後が正（税率はお渡しした時点の意思で決まるため）
--   ・税額は注文ごとに1回だけ割り出す（税抜を切り捨て、残りを消費税）。
--     持ち帰り 8% → 税抜 = 税込 × 100 ÷ 108 の切り捨て
--     店内飲食 10% → 税抜 = 税込 × 10 ÷ 11 の切り捨て
--     整数で計算しているので、src/lib/tax.ts（小数で割る）とは
--     割り切れる金額の注文で1円ずれることがあります。こちらが算術上正しい値です。
-- ============================================================


-- ------------------------------------------------------------
-- (1) イートイン／テイクアウト別とトータル
-- ------------------------------------------------------------
WITH target AS (
  SELECT o.dining_style,
         o.total_amount AS gross,
         CASE o.dining_style
           WHEN 'eat_in'  THEN (o.total_amount * 10)  / 11
           ELSE                (o.total_amount * 100) / 108
         END AS net
  FROM orders o
  WHERE o.created_at >= TIMESTAMPTZ '2026-11-08 12:00:00+09'
    AND o.order_status = 'confirmed'
    AND o.payment_status = 'paid'
)
SELECT CASE
         WHEN GROUPING(dining_style) = 1 THEN 'トータル'
         WHEN dining_style = 'eat_in' THEN 'イートイン（10%）'
         ELSE 'テイクアウト（8%）'
       END                    AS 区分,
       count(*)               AS 件数,
       sum(gross)             AS 売上_税込,
       sum(net)               AS 売上_税抜,
       sum(gross - net)       AS 消費税
FROM target
GROUP BY ROLLUP (dining_style)
ORDER BY GROUPING(dining_style), dining_style;


-- ------------------------------------------------------------
-- (2) 予約／店頭販売に分けた内訳（(1) の中身の確認用）
-- ------------------------------------------------------------
SELECT CASE o.source WHEN 'walk_in' THEN '店頭販売' ELSE '予約' END AS 経路,
       CASE o.dining_style WHEN 'eat_in' THEN 'イートイン' ELSE 'テイクアウト' END AS 区分,
       count(*) AS 件数,
       sum(o.total_amount) AS 売上_税込,
       sum(CASE o.dining_style
             WHEN 'eat_in' THEN (o.total_amount * 10) / 11
             ELSE (o.total_amount * 100) / 108
           END) AS 売上_税抜,
       sum(o.total_amount - CASE o.dining_style
             WHEN 'eat_in' THEN (o.total_amount * 10) / 11
             ELSE (o.total_amount * 100) / 108
           END) AS 消費税,
       count(*) FILTER (WHERE o.dining_style_changed_at IS NOT NULL) AS うち当日に区分変更
FROM orders o
WHERE o.created_at >= TIMESTAMPTZ '2026-11-08 12:00:00+09'
  AND o.order_status = 'confirmed'
  AND o.payment_status = 'paid'
GROUP BY 1, 2
ORDER BY 1, 2;


-- ------------------------------------------------------------
-- (3) 売上に入れなかった注文
--
--   ここに未入金（pending）が残っていたら、店頭の現地払いで
--   入金の記録が漏れている可能性があります。
-- ------------------------------------------------------------
SELECT o.order_status, o.payment_status,
       CASE o.source WHEN 'walk_in' THEN '店頭販売' ELSE '予約' END AS 経路,
       count(*) AS 件数,
       sum(o.total_amount) AS 金額_税込
FROM orders o
WHERE o.created_at >= TIMESTAMPTZ '2026-11-08 12:00:00+09'
  AND NOT (o.order_status = 'confirmed' AND o.payment_status = 'paid')
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;
