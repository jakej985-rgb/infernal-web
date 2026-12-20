-- Only one open or claimed shop request may exist per shop code.
-- This closes races between simultaneous submit-shop-request calls and between
-- claim and submit: the database rejects a second row for the same shop_id
-- while a request is pending, approved, or claimed.
--
-- Claimed requests stay in the index because the shop code became an
-- organization. Rejected requests are outside the index, so a rejected shop
-- code can be submitted again.

DROP INDEX IF EXISTS public.requests_one_open_per_shop_idx;
CREATE UNIQUE INDEX requests_one_open_per_shop_idx
ON public.requests (shop_id)
WHERE status IN ('pending', 'approved', 'claimed');
