-- 売上の総数：イートイン／テイクアウト別の金額・構成比・消費税。
--
-- 税率は提供区分で変わります（テイクアウト 8% / イートイン 10%）。売値は
-- どちらも同じなので、変わるのは「お店に残る額」と「納める税額」です。
--
-- **丸めは注文ごとに1回だけ**です（`src/lib/tax.ts` と同じ）。商品1点ずつ
-- 丸めて足すと、合計が実際に決済した額と1〜2円ずれて、Square の明細と
-- 突き合わせられなくなります。税抜を切り捨て、残りを消費税とすることで
-- 税抜 + 消費税 が必ず決済額ちょうどになります。
--
-- **割り算を float8 で書いているのは、アプリに合わせるためです。** アプリは
-- JavaScript の `Math.floor(total / 1.1)` で計算しており、1.1 は2進数で
-- きっかり表せません。Postgres の既定（numeric）は10進で正確に計算するので、
-- 税込がちょうど割り切れる額（イートインの 1,100円、テイクアウトの 1,890円
-- など）で税抜が1円ずれます。ここでは**画面や CSV と同じ数字**が出ることを
-- 優先しました。税務申告に使う数字は CSV と突き合わせてください。
--
-- 対象は管理画面の「総売上」と同じ条件です：
--   order_status が confirmed / temporary（＝キャンセル以外）
--   かつ payment_status = 'paid'（＝決済済み）
-- 当日店頭の現地払いで未決済のものは入りません。②で別に出します。
--
-- **2026-11-08 12:00（日本時間）以降に絞っています。** それ以前の注文は
-- 2026-12-04 時点で38件すべてがキャンセル済みで、有効な売上は1件もありません
-- （公開前の試し注文と見られます）。絞らないとキャンセル済みの試し分が
-- ②の集計に紛れて、本番の数字と見分けがつかなくなります。

-- ① 本題：区分ごとの件数・売上・構成比・税抜・消費税と、その合計
WITH calc AS (
  SELECT
    o.dining_style::text AS style,
    o.total_amount,
    floor(
      o.total_amount::float8
      / (CASE o.dining_style WHEN 'eat_in' THEN 1.10::float8 ELSE 1.08::float8 END)
    )::int AS net
  FROM orders o
  WHERE o.order_status IN ('confirmed', 'temporary')
    AND o.payment_status = 'paid'
    AND o.created_at >= '2026-11-08 12:00:00+09'::timestamptz
)
SELECT
  -- GROUPING で合計行を見分けます。CASE だけだと、合計行（style が NULL）が
  -- ELSE に落ちて「テイクアウト」と表示されてしまいます。
  CASE
    WHEN grouping(style) = 1 THEN '◆ 合計'
    WHEN style = 'eat_in'    THEN 'イートイン'
    ELSE                          'テイクアウト'
  END                                             AS 区分,
  count(*)::int                                   AS 件数,
  sum(total_amount)::int                          AS 売上_税込,
  round(
    100.0 * sum(total_amount)
    / NULLIF((SELECT sum(total_amount) FROM calc), 0), 1
  )                                               AS 構成比_percent,
  sum(net)::int                                   AS 税抜,
  sum(total_amount - net)::int                    AS 消費税
FROM calc
GROUP BY ROLLUP(style)
-- 日本語のラベルで並べると順序が環境任せになるので、合計行を最後に固定します。
ORDER BY grouping(style), style;


-- ② 取りこぼしの確認：決済済み以外がどれだけあるか
--    現地払いの未決済が残っていれば、①の合計はその分だけ実売より小さい
--    キャンセル済みなのに決済済みのままのものも、ここで見えます。返金は
--    Square の管理画面での手作業なので、アプリ側は 'paid' のまま残ります。
SELECT
  CASE WHEN o.created_at >= '2026-11-08 12:00:00+09'::timestamptz
       THEN 'A: 11/8 12:00 以降' ELSE 'B: それ以前' END AS 範囲,
  o.order_status::text     AS 注文状態,
  o.payment_status::text   AS 決済状態,
  o.source::text           AS 経路,
  count(*)::int            AS 件数,
  sum(o.total_amount)::int AS 金額_税込
FROM orders o
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 3, 4;
