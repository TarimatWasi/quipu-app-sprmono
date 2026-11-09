\set ON_ERROR_STOP on
SET TIME ZONE 'America/Lima';
DO $$ BEGIN
  IF (SELECT count(*) FROM users WHERE role='ADMIN')<>5
      OR (SELECT count(*) FROM environments)<>50 OR (SELECT count(*) FROM payment_proofs)<>8000
      OR (SELECT count(*) FROM guests)<>50 OR (SELECT count(*) FROM contracts)<>100
      OR (SELECT count(*) FROM stays)<>300 OR (SELECT count(*) FROM payments)<>2700
      OR (SELECT count(*) FROM refunds)<>120 THEN
    RAISE EXCEPTION 'Invalid fixture cardinalities';
  END IF;
  IF EXISTS (SELECT 1 FROM contracts a JOIN contracts b ON a.environment_id=b.environment_id
      AND a.id<b.id AND daterange(a.start_date,a.end_date,'[]') && daterange(b.start_date,b.end_date,'[]'))
    OR EXISTS (SELECT 1 FROM stays a JOIN stays b ON a.environment_id=b.environment_id AND a.id<b.id
      AND daterange(a.start_date,a.end_date,'[]') && daterange(b.start_date,b.end_date,'[]'))
    OR EXISTS (SELECT 1 FROM stays a JOIN contracts b ON a.environment_id=b.environment_id
      AND daterange(a.start_date,a.end_date,'[]') && daterange(b.start_date,b.end_date,'[]')) THEN
    RAISE EXCEPTION 'Overlapping occupancy';
  END IF;
  IF EXISTS (SELECT 1 FROM payments p JOIN (SELECT payment_id,sum(declared_amount) d,
      sum(verified_amount) v,count(*) n FROM payment_proofs GROUP BY payment_id) x ON x.payment_id=p.id
      WHERE p.amount<>x.d OR p.verified_amount<>x.v OR x.n NOT BETWEEN 1 AND 5) THEN
    RAISE EXCEPTION 'Proof allocation inconsistent';
  END IF;
  IF EXISTS (SELECT 1 FROM refunds r JOIN payments p ON p.id=r.from_payment_id
      WHERE r.guest_id<>p.guest_id OR p.status<>'APPROVED' OR r.refunded_on>DATE '2026-11-08')
    OR EXISTS (SELECT 1 FROM refunds r JOIN payments p ON p.id=r.from_payment_id
      GROUP BY p.id,p.verified_amount HAVING sum(r.amount)>p.verified_amount-
        CASE WHEN p.contract_id IS NOT NULL THEN 800 ELSE 150 END) THEN
    RAISE EXCEPTION 'Refund origin or amount inconsistent';
  END IF;
  IF (SELECT sum(amount) FROM refunds)<>1900 THEN RAISE EXCEPTION 'Refund total mismatch'; END IF;
END $$;
-- Public manifest excludes password hashes and authentication state.
SELECT json_build_object('fixture','D-REF','seed',20261108,'anchor','2026-11-08',
  'users',(SELECT count(*) FROM users),'guests',(SELECT count(*) FROM guests),
  'contracts',(SELECT count(*) FROM contracts),'stays',(SELECT count(*) FROM stays),
  'payments',(SELECT count(*) FROM payments),'proofs',(SELECT count(*) FROM payment_proofs),
  'refunds',(SELECT count(*) FROM refunds),'refundsTotal',(SELECT sum(amount) FROM refunds),
  'refundsMd5',(SELECT md5(string_agg(row_to_json(r)::text,'' ORDER BY id)) FROM refunds r),
  'guestsMd5',(SELECT md5(string_agg(row_to_json(g)::text,'' ORDER BY id)) FROM guests g),
  'contractsMd5',(SELECT md5(string_agg(row_to_json(c)::text,'' ORDER BY id)) FROM contracts c),
  'staysMd5',(SELECT md5(string_agg(row_to_json(s)::text,'' ORDER BY id)) FROM stays s),
  'environmentsMd5',(SELECT md5(string_agg(row_to_json(e)::text,'' ORDER BY id)) FROM environments e),
  'paymentsMd5',(SELECT md5(string_agg(row_to_json(p)::text,'' ORDER BY id)) FROM payments p),
  'proofsMd5',(SELECT md5(string_agg(row_to_json(p)::text,'' ORDER BY id)) FROM payment_proofs p));
