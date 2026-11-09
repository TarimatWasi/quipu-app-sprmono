-- TAR-335: D-REF, targeted read fixture. Fixed seed 20261108; not the full D1/D2.
-- Only on a fresh database after Flyway; no TRUNCATE, DELETE or schema changes.
\set ON_ERROR_STOP on
BEGIN;
SET TIME ZONE 'America/Lima';
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM users) OR EXISTS (SELECT 1 FROM guests)
      OR EXISTS (SELECT 1 FROM environments) THEN
    RAISE EXCEPTION 'Fixture requires an empty isolated database';
  END IF;
END $$;

INSERT INTO users (id,email,document_type,document_number,password_hash,role,name,
                   must_change_password,status,created_date,last_modified_date)
SELECT n,'fixture-admin-'||n||'@example.test','DNI',lpad(n::text,8,'0'),
       '__PASSWORD_HASH__','ADMIN','Fixture Admin '||n,false,'ACTIVE',
       '2014-01-01 12:00:00-05','2014-01-01 12:00:00-05'
FROM generate_series(1,5) n;

INSERT INTO environments (id,code,type,status,created_date,last_modified_date,created_by_id,last_modified_by_id)
SELECT n,'FIX-'||lpad(n::text,3,'0'),'ROOM','ACTIVE',
       '2014-01-01 12:00:00-05','2014-01-01 12:00:00-05',1,1
FROM generate_series(1,50) n;

INSERT INTO guests (id,full_name,document_type,document_number,guest_type,status,
                    personal_data_completed_at,documents_step_completed_at,
                    created_date,last_modified_date,created_by_id,last_modified_by_id)
SELECT n,'Fixture Guest '||n,'DNI',lpad((10000000+n)::text,8,'0'),
       CASE WHEN n<=30 THEN 'CONTRACT' ELSE 'TEMPORARY' END,'ACTIVE',
       '2014-01-01 12:00:00-05','2014-01-01 12:00:00-05',
       '2014-01-01 12:00:00-05','2014-01-01 12:00:00-05',1,1
FROM generate_series(1,50) n;

-- Four 24-month historical contracts for guests 1..10, three for 11..30.
-- Each guest has a separate room; renewals do not overlap.
INSERT INTO contracts (id,guest_id,environment_id,start_date,end_date,monthly_amount,
  payment_day,grace_days,file_key,original_name,size_bytes,created_date,last_modified_date,
  created_by_id,last_modified_by_id)
SELECT row_number() OVER (ORDER BY g,part),g,g,
       (DATE '2026-11-01' - make_interval(months => (parts-part+1)*24))::date,
       (DATE '2026-11-01' - make_interval(months => (parts-part)*24) - INTERVAL '1 day')::date,
       800,5,3,'fixture/contracts/'||g||'-'||part||'.pdf','synthetic.pdf',10,
       '2014-01-01 12:00:00-05','2014-01-01 12:00:00-05',1,1
FROM generate_series(1,30) g
CROSS JOIN LATERAL (SELECT CASE WHEN g<=10 THEN 4 ELSE 3 END parts) size
CROSS JOIN LATERAL generate_series(1,parts) part;

-- Fifteen historical stays per temporary guest, with disjoint dates in separate rooms.
INSERT INTO stays (id,guest_id,environment_id,start_date,end_date,agreed_amount,
  created_date,last_modified_date,created_by_id,last_modified_by_id)
SELECT (g-31)*15+part,g,g,
       DATE '2026-11-01'-(16-part)*10,
       DATE '2026-11-01'-(16-part)*10+4,150,
       '2026-05-01 12:00:00-05','2026-05-01 12:00:00-05',1,1
FROM generate_series(31,50) g CROSS JOIN generate_series(1,15) part;

INSERT INTO payments (id,guest_id,contract_id,stay_id,period,amount,verified_amount,status,
  reviewed_at,reviewed_by_id,recorded_by,created_date,last_modified_date,submitted_at,
  created_by_id,last_modified_by_id)
SELECT c.id*100+m,c.guest_id,c.id,NULL,(c.start_date+make_interval(months=>m-1))::date,
       CASE WHEN m=24 THEN 820 ELSE 800 END,CASE WHEN m=24 THEN 820 ELSE 800 END,
       'APPROVED',(c.start_date+make_interval(months=>m-1))::timestamptz+INTERVAL '12 hours',
       1+(c.id%5),'ADMIN',(c.start_date+make_interval(months=>m-1))::timestamptz,
       (c.start_date+make_interval(months=>m-1))::timestamptz+INTERVAL '12 hours',
       (c.start_date+make_interval(months=>m-1))::timestamptz,1+(c.id%5),1+(c.id%5)
FROM contracts c CROSS JOIN generate_series(1,24) m;

INSERT INTO payments (id,guest_id,contract_id,stay_id,period,amount,verified_amount,status,
  reviewed_at,reviewed_by_id,recorded_by,created_date,last_modified_date,submitted_at,
  created_by_id,last_modified_by_id)
SELECT 100000+s.id,s.guest_id,NULL,s.id,NULL,170,170,'APPROVED',
       s.start_date::timestamptz+INTERVAL '12 hours',1+(s.id%5),'ADMIN',
       s.start_date::timestamptz,s.start_date::timestamptz+INTERVAL '12 hours',
       s.start_date::timestamptz,1+(s.id%5),1+(s.id%5)
FROM stays s;

-- 1..5 cash proofs: independent cent allocation preserves the payment sum exactly.
INSERT INTO payment_proofs (id,payment_id,kind,declared_amount,verified_amount,method,uploaded_by,
  received_on,created_date,last_modified_date,created_by_id,last_modified_by_id)
SELECT p.id*10+n,p.id,'CASH',
       (floor(p.amount*100/count)+(CASE WHEN n<=mod((p.amount*100)::int,count) THEN 1 ELSE 0 END))/100,
       (floor(p.amount*100/count)+(CASE WHEN n<=mod((p.amount*100)::int,count) THEN 1 ELSE 0 END))/100,
       'Fixture cash','ADMIN',p.created_date::date,p.created_date,p.last_modified_date,
       p.created_by_id,p.last_modified_by_id
FROM payments p CROSS JOIN LATERAL (SELECT 1+mod(p.id+20261108,5)::int count) parts
CROSS JOIN LATERAL generate_series(1,count) n;

INSERT INTO payment_reviews (id,payment_id,decision,reviewed_at,reviewed_by_id,
  created_date,last_modified_date,created_by_id,last_modified_by_id)
SELECT id,id,'APPROVED',reviewed_at,reviewed_by_id,reviewed_at,reviewed_at,reviewed_by_id,reviewed_by_id
FROM payments;

-- Fully refund older contract origins before returning 10 of each guest's last origin.
INSERT INTO refunds (id,guest_id,from_payment_id,amount,refunded_on,method,note,
  created_date,last_modified_date,created_by_id,last_modified_by_id)
SELECT c.id,c.guest_id,c.id*100+24,
       CASE WHEN c.id=(SELECT max(x.id) FROM contracts x WHERE x.guest_id=c.guest_id) THEN 10 ELSE 20 END,
       DATE '2026-11-08','Fixture cash','Synthetic fixture',
       TIMESTAMPTZ '2026-11-08 12:00:00-05'+c.id*INTERVAL '1 second',
       TIMESTAMPTZ '2026-11-08 12:00:00-05'+c.id*INTERVAL '1 second',1+(c.id%5),1+(c.id%5)
FROM contracts c;

-- Partial refunds of the oldest stay of each temporary guest, interleaved in the page order.
INSERT INTO refunds (id,guest_id,from_payment_id,amount,refunded_on,method,note,
  created_date,last_modified_date,created_by_id,last_modified_by_id)
SELECT 100+g-30,g,100000+(g-31)*15+1,10,DATE '2026-11-08','Fixture cash','Synthetic fixture',
       TIMESTAMPTZ '2026-11-08 12:00:00-05'+((g-30)*5+1)*INTERVAL '1 second',
       TIMESTAMPTZ '2026-11-08 12:00:00-05'+((g-30)*5+1)*INTERVAL '1 second',1,1
FROM generate_series(31,50) g;

-- Sequence blocks above every explicit id: safe if later isolated tests write via Hibernate.
SELECT setval('users_seq',10001,false);
SELECT setval('environments_seq',10001,false);
SELECT setval('guests_seq',10001,false);
SELECT setval('contracts_seq',10001,false);
SELECT setval('stays_seq',10001,false);
SELECT setval('payments_seq',1000001,false);
SELECT setval('payment_proofs_seq',10000001,false);
SELECT setval('payment_reviews_seq',1000001,false);
SELECT setval('refunds_seq',10001,false);
COMMIT;
