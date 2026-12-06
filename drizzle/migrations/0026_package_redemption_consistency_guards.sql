DO $$ DECLARE d text; BEGIN
 SELECT pg_get_functiondef(oid) INTO d FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='consume_service_benefit';
 IF position('IF p_benefit_type=''package'' THEN' IN d)=0 THEN RAISE EXCEPTION 'Benefit function changed'; END IF;
 EXECUTE replace(d,'IF p_benefit_type=''package'' THEN','IF p_benefit_type=''package'' THEN IF EXISTS(SELECT 1 FROM public.customer_package_credits c JOIN public.customer_packages p ON p.id=c.customer_package_id WHERE c.id=p_credit_id AND p.request_id IS NOT NULL) THEN RAISE EXCEPTION ''Use o consumo protegido de pacotes''; END IF;');
 SELECT pg_get_functiondef(oid) INTO d FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='purchase_service_package';
 EXECUTE replace(d,'IF FOUND THEN RETURN v_id; END IF;','IF FOUND THEN IF NOT EXISTS(SELECT 1 FROM public.customer_packages WHERE id=v_id AND client_id=p_client AND package_id=p_package AND amount_paid=p_amount) OR EXISTS(SELECT 1 FROM public.sales s JOIN public.customer_package_credits c ON c.id=s.package_credit_id WHERE c.customer_package_id=v_id AND s.package_action=''purchase'' AND (s.professional_id IS DISTINCT FROM p_professional OR s.payment_method IS DISTINCT FROM p_method)) THEN RAISE EXCEPTION ''Esta tentativa pertence a outra compra''; END IF; RETURN v_id; END IF;');
 SELECT pg_get_functiondef(oid) INTO d FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='redeem_package_credit';
 d=replace(d,'IF FOUND THEN RETURN v_id; END IF;','IF FOUND THEN IF NOT EXISTS(SELECT 1 FROM public.service_benefit_consumptions WHERE id=v_id AND package_credit_id=p_credit AND professional_id=p_professional AND comanda_item_id IS NOT DISTINCT FROM p_item) THEN RAISE EXCEPTION ''Esta tentativa pertence a outro consumo''; END IF; RETURN v_id; END IF;');
 d=replace(d,'v_reference=coalesce(c.unit_price_snapshot,svc.price);','IF c.kind_snapshot IS NOT NULL AND c.kind_snapshot<>svc.kind THEN RAISE EXCEPTION ''O tipo do item foi alterado; revise o pacote''; END IF; v_reference=coalesce(c.unit_price_snapshot,svc.price);');
 d=replace(d,'RETURN v_id;'||chr(10)||'END','PERFORM public.recalculate_client_stats(p.client_id); RETURN v_id;'||chr(10)||'END');
 EXECUTE d;
 SELECT pg_get_functiondef(oid) INTO d FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='reverse_package_consumption';
 d=replace(d,'IF u.comanda_id IS NOT NULL THEN PERFORM 1 FROM public.comandas WHERE id=u.comanda_id FOR UPDATE; END IF;','IF u.comanda_id IS NOT NULL THEN PERFORM 1 FROM public.comandas WHERE id=u.comanda_id FOR UPDATE; IF EXISTS(SELECT 1 FROM public.comandas WHERE id=u.comanda_id AND status=''paid'') THEN RAISE EXCEPTION ''Consumo de comanda paga possui histórico protegido''; END IF; END IF;');
 EXECUTE d;
END $$;