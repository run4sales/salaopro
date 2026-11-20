CREATE OR REPLACE FUNCTION public.guard_comanda_billing() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
 IF TG_OP='UPDATE' AND OLD.status IN ('paid','canceled') AND (NEW.status,NEW.total,NEW.discount) IS DISTINCT FROM (OLD.status,OLD.total,OLD.discount) THEN RAISE EXCEPTION 'Comanda encerrada não pode ser faturada novamente'; END IF;
 IF TG_OP='UPDATE' AND (NEW.appointment_id,NEW.establishment_id,NEW.client_id) IS DISTINCT FROM (OLD.appointment_id,OLD.establishment_id,OLD.client_id) THEN RAISE EXCEPTION 'O vínculo da comanda não pode ser alterado'; END IF;
 IF NEW.appointment_id IS NOT NULL AND (TG_OP='INSERT' OR NEW.status IN ('open','awaiting_payment')) THEN
  PERFORM 1 FROM public.appointments a WHERE a.id=NEW.appointment_id AND a.establishment_id=NEW.establishment_id AND a.client_id=NEW.client_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Agendamento e cliente não pertencem ao salão'; END IF;
  IF TG_OP='INSERT' AND EXISTS(SELECT 1 FROM public.comandas c WHERE c.appointment_id=NEW.appointment_id AND c.establishment_id=NEW.establishment_id AND c.status IN ('open','awaiting_payment','paid')) THEN RAISE EXCEPTION USING ERRCODE='23505',MESSAGE='Este agendamento já possui uma comanda'; END IF;
  IF (TG_OP='INSERT' OR NEW.status IN ('open','awaiting_payment')) AND EXISTS(SELECT 1 FROM public.sales s WHERE s.appointment_id=NEW.appointment_id AND s.establishment_id=NEW.establishment_id AND s.deleted_at IS NULL) THEN RAISE EXCEPTION 'Este agendamento já foi faturado'; END IF;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.guard_comanda_billing() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.guard_comanda_billing() TO service_role;
CREATE OR REPLACE FUNCTION public.ensure_appointment_comanda(p_establishment uuid,p_appointment uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE a public.appointments%rowtype; v_id uuid; v_status text; v_total numeric; v_primary uuid;
BEGIN
 IF auth.uid() IS NULL OR NOT (public.is_establishment_admin(p_establishment,auth.uid()) OR public.staff_owns_appointment(p_appointment,p_establishment)) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Sem permissão para abrir este atendimento'; END IF;
 SELECT * INTO a FROM public.appointments WHERE id=p_appointment AND establishment_id=p_establishment FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Agendamento não encontrado'; END IF;
 IF EXISTS(SELECT 1 FROM public.comandas WHERE appointment_id=a.id AND establishment_id=p_establishment AND status='paid') OR EXISTS(SELECT 1 FROM public.sales WHERE appointment_id=a.id AND establishment_id=p_establishment AND deleted_at IS NULL) THEN RAISE EXCEPTION 'Este agendamento já foi faturado'; END IF;
 IF a.status IN ('canceled','cancelled','completed') THEN RAISE EXCEPTION 'Agendamento encerrado não pode iniciar atendimento'; END IF;
 SELECT id,status INTO v_id,v_status FROM public.comandas WHERE appointment_id=a.id AND establishment_id=p_establishment AND status IN ('open','awaiting_payment') ORDER BY opened_at,id LIMIT 1;
 IF v_id IS NOT NULL THEN RETURN v_id; END IF;
 v_primary:=a.professional_id;
 SELECT coalesce(sum(unit_price),0) INTO v_total FROM public.appointment_services WHERE appointment_id=a.id AND establishment_id=p_establishment;
 IF NOT EXISTS(SELECT 1 FROM public.appointment_services WHERE appointment_id=a.id AND establishment_id=p_establishment) THEN
  SELECT coalesce(a.service_amount,s.price,0) INTO v_total FROM public.services s WHERE s.id=a.service_id AND s.establishment_id=p_establishment;
  IF NOT FOUND THEN RAISE EXCEPTION 'Serviço do agendamento não encontrado'; END IF;
 END IF;
 INSERT INTO public.comandas(establishment_id,appointment_id,client_id,status,subtotal,total) VALUES(p_establishment,a.id,a.client_id,'open',v_total,v_total) RETURNING id INTO v_id;
 INSERT INTO public.comanda_items(establishment_id,comanda_id,kind,service_id,name,qty,unit_price,total,professional_id,commission_percentage,commission_amount)
 SELECT p_establishment,v_id,'service',s.id,s.name,1,aps.unit_price,aps.unit_price,v_primary,s.commission_solo,aps.unit_price*s.commission_solo/100 FROM public.appointment_services aps JOIN public.services s ON s.id=aps.service_id AND s.establishment_id=p_establishment WHERE aps.appointment_id=a.id AND aps.establishment_id=p_establishment;
 IF NOT FOUND THEN
  INSERT INTO public.comanda_items(establishment_id,comanda_id,kind,service_id,name,qty,unit_price,total,professional_id,commission_percentage,commission_amount)
  SELECT p_establishment,v_id,'service',s.id,s.name,1,v_total,v_total,v_primary,s.commission_solo,v_total*s.commission_solo/100 FROM public.services s WHERE s.id=a.service_id AND s.establishment_id=p_establishment;
 END IF;
 UPDATE public.appointments SET status='in_service' WHERE id=a.id AND establishment_id=p_establishment;
 RETURN v_id;
END $$;
REVOKE ALL ON FUNCTION public.ensure_appointment_comanda(uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ensure_appointment_comanda(uuid,uuid) TO authenticated,service_role;
COMMENT ON FUNCTION public.ensure_appointment_comanda(uuid,uuid) IS 'Atomic, appointment-locked creation and retry recovery; never reopens paid billing or rewrites price snapshots.';