-- 1. Thêm cột description_html cho bảng products
ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS description_html text;

-- 2. Tạo bảng banners
CREATE TABLE IF NOT EXISTS public.banners (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL DEFAULT '',
  subtitle text DEFAULT '',
  position text NOT NULL DEFAULT 'strip',
  status text NOT NULL DEFAULT 'published',
  link_url text DEFAULT '',
  image_url text DEFAULT '',
  starts_at timestamptz,
  ends_at timestamptz,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.banners ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'banners' AND policyname = 'Public read published banners'
  ) THEN
    CREATE POLICY "Public read published banners"
      ON public.banners FOR SELECT
      TO anon, authenticated
      USING (status = 'published');
  END IF;
END $$;

-- 3. Tạo hàm RPC get_top_customers(_year) tự tương thích mọi tên cột của bảng orders
CREATE OR REPLACE FUNCTION public.get_top_customers(_year integer DEFAULT EXTRACT(YEAR FROM now())::integer)
RETURNS TABLE (
  name text,
  phone_masked text,
  total numeric
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  WITH parsed AS (
    SELECT to_jsonb(o) AS j FROM public.orders o
  ),
  norm AS (
    SELECT
      COALESCE(
        NULLIF(trim(j->>'customer_name'), ''),
        NULLIF(trim(j->>'name'), ''),
        NULLIF(trim(j->>'full_name'), ''),
        'Khách hàng'
      ) AS cust_name,
      regexp_replace(
        COALESCE(j->>'phone', j->>'customer_phone', j->>'phone_number', ''),
        '\D', '', 'g'
      ) AS clean_phone,
      COALESCE(
        NULLIF(j->>'total', '')::numeric,
        NULLIF(j->>'total_amount', '')::numeric,
        NULLIF(j->>'amount', '')::numeric,
        0
      ) AS order_total,
      COALESCE(j->>'status', '') AS order_status,
      COALESCE(NULLIF(j->>'created_at', '')::timestamptz, now()) AS order_created_at
    FROM parsed
  )
  SELECT
    cust_name AS name,
    CASE
      WHEN length(clean_phone) >= 7 THEN left(clean_phone, 3) || '****' || right(clean_phone, 3)
      ELSE '***'
    END AS phone_masked,
    SUM(order_total)::numeric AS total
  FROM norm
  WHERE EXTRACT(YEAR FROM order_created_at)::integer = _year
    AND order_status NOT IN ('cancelled', 'canceled', 'refunded')
  GROUP BY 1, 2
  ORDER BY total DESC
  LIMIT 10;
$$;

GRANT EXECUTE ON FUNCTION public.get_top_customers(integer) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
