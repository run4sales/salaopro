import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';

test('atomic comanda: retry, snapshots, canceled history, billing and tenant isolation', { skip: process.env.RUN_COMANDA_DB_TESTS !== '1' }, () => {
  const result = execFileSync('psql', ['-X', '-v', 'ON_ERROR_STOP=1', '-At'], { encoding: 'utf8', input: `
BEGIN;
-- The sandbox connection cannot assume an end-user role. Clone the deployed
-- function transactionally to exercise its exact body; check API grants too.
DO $$ DECLARE fn text; definition text; tbl text; BEGIN
 IF NOT has_function_privilege('authenticated','public.ensure_appointment_comanda(uuid,uuid)','EXECUTE') OR has_function_privilege('anon','public.ensure_appointment_comanda(uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'Incorrect RPC grants'; END IF;
 FOREACH tbl IN ARRAY ARRAY['profiles','services','clients','professionals','appointments','appointment_services','appointment_professionals','establishment_users','comandas','comanda_items','sales'] LOOP
  EXECUTE format('CREATE TEMP TABLE %I (LIKE public.%I INCLUDING DEFAULTS)',tbl,tbl);
  IF tbl IN ('profiles','services','clients','professionals','establishment_users') THEN EXECUTE format('INSERT INTO pg_temp.%I SELECT * FROM public.%I',tbl,tbl); END IF;
 END LOOP;
 FOREACH fn IN ARRAY ARRAY['is_establishment_admin(uuid,uuid)','staff_owns_appointment(uuid,uuid)','guard_comanda_billing()','ensure_appointment_comanda(uuid,uuid)'] LOOP
  definition:=pg_get_functiondef(('public.'||fn)::regprocedure);
  definition:=replace(definition,'auth.uid()', 'nullif(current_setting(''request.jwt.claim.sub'',true),'''')::uuid');
  definition:=replace(definition,'public.is_establishment_admin','pg_temp.is_establishment_admin');
  definition:=replace(definition,'public.staff_owns_appointment','pg_temp.staff_owns_appointment');
  definition:=replace(definition,'public.ensure_appointment_comanda','pg_temp.ensure_appointment_comanda');
  definition:=replace(definition,'public.guard_comanda_billing','pg_temp.guard_comanda_billing');
  FOREACH tbl IN ARRAY ARRAY['profiles','services','clients','professionals','appointments','appointment_services','appointment_professionals','establishment_users','comandas','comanda_items','sales'] LOOP definition:=replace(definition,'public.'||tbl,'pg_temp.'||tbl); END LOOP;
  EXECUTE definition;
 END LOOP;
END $$;
CREATE TRIGGER guard_comanda_billing BEFORE INSERT OR UPDATE ON pg_temp.comandas FOR EACH ROW EXECUTE FUNCTION pg_temp.guard_comanda_billing();
SET LOCAL search_path=pg_temp,public;
DO $$
DECLARE p profiles%rowtype; a uuid:=gen_random_uuid(); c uuid; again uuid; svc uuid; cl uuid; prof uuid; n int;
BEGIN
 SELECT * INTO p FROM profiles WHERE EXISTS(SELECT 1 FROM services WHERE establishment_id=profiles.id) AND EXISTS(SELECT 1 FROM clients WHERE establishment_id=profiles.id) AND EXISTS(SELECT 1 FROM professionals WHERE establishment_id=profiles.id) LIMIT 1;
 IF p.id IS NULL THEN RAISE EXCEPTION 'Missing fixture catalogs'; END IF;
 SELECT id INTO svc FROM services WHERE establishment_id=p.id LIMIT 1;
 SELECT id INTO cl FROM clients WHERE establishment_id=p.id LIMIT 1;
 SELECT id INTO prof FROM professionals WHERE establishment_id=p.id LIMIT 1;
 PERFORM set_config('request.jwt.claim.sub',p.user_id::text,true);
 PERFORM set_config('request.jwt.claim.role','authenticated',true);
 INSERT INTO appointments(id,establishment_id,client_id,service_id,professional_id,appointment_date,duration_minutes,service_amount,status) VALUES(a,p.id,cl,svc,prof,'2040-01-01 12:00:00+00',30,0,'scheduled');
 c:=pg_temp.ensure_appointment_comanda(p.id,a);
 again:=pg_temp.ensure_appointment_comanda(p.id,a);
 IF c<>again THEN RAISE EXCEPTION 'Retry duplicated header'; END IF;
 SELECT count(*) INTO n FROM comanda_items WHERE comanda_id=c;
 IF n<>1 OR (SELECT total FROM comandas WHERE id=c)<>0 THEN RAISE EXCEPTION 'Free snapshot or items changed'; END IF;
 IF (SELECT status FROM appointments WHERE id=a)<>'in_service' THEN RAISE EXCEPTION 'Status not atomic'; END IF;
 BEGIN
  INSERT INTO comandas(establishment_id,appointment_id,client_id) VALUES(p.id,a,cl);
  RAISE EXCEPTION 'Direct duplicate accepted';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 UPDATE comandas SET status='canceled' WHERE id=c;
 UPDATE appointments SET status='scheduled' WHERE id=a;
 INSERT INTO appointment_services(establishment_id,appointment_id,service_id,unit_price,price_source) VALUES(p.id,a,svc,73,'negotiated');
 again:=pg_temp.ensure_appointment_comanda(p.id,a);
 IF again=c OR (SELECT total FROM comandas WHERE id=again)<>73 THEN RAISE EXCEPTION 'Canceled history or negotiated snapshot changed'; END IF;
 IF (SELECT count(*) FROM comanda_items WHERE comanda_id=again)<>1 THEN RAISE EXCEPTION 'Seed duplicated'; END IF;
 UPDATE comandas SET status='paid' WHERE id=again;
 BEGIN
  PERFORM pg_temp.ensure_appointment_comanda(p.id,a);
  RAISE EXCEPTION 'Paid appointment reopened';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Este agendamento já foi faturado' THEN RAISE; END IF; END;
 PERFORM set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 BEGIN
  PERFORM pg_temp.ensure_appointment_comanda(p.id,a);
  RAISE EXCEPTION 'Other user accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
SELECT 'comanda rules passed';
` });
  assert.match(result, /comanda rules passed/);
});