ALTER TABLE public.customer_packages ADD COLUMN IF NOT EXISTS request_id uuid, ADD COLUMN IF NOT EXISTS name_snapshot text;
CREATE UNIQUE INDEX IF NOT EXISTS customer_packages_request_idx ON public.customer_packages(establishment_id,request_id) WHERE request_id IS NOT NULL;
ALTER TABLE public.customer_package_credits ADD COLUMN IF NOT EXISTS name_snapshot text, ADD COLUMN IF NOT EXISTS kind_snapshot text, ADD COLUMN IF NOT EXISTS unit_price_snapshot numeric;
ALTER TABLE public.sales ADD COLUMN IF NOT EXISTS package_credit_id uuid REFERENCES public.customer_package_credits(id), ADD COLUMN IF NOT EXISTS package_action text, ADD COLUMN IF NOT EXISTS commission_base_amount numeric;
CREATE INDEX IF NOT EXISTS sales_package_credit_idx ON public.sales(package_credit_id);
ALTER TABLE public.service_benefit_consumptions ADD COLUMN IF NOT EXISTS request_id uuid, ADD COLUMN IF NOT EXISTS sale_id uuid REFERENCES public.sales(id), ADD COLUMN IF NOT EXISTS comanda_item_id uuid REFERENCES public.comanda_items(id), ADD COLUMN IF NOT EXISTS reversal_reason text;
CREATE UNIQUE INDEX IF NOT EXISTS package_consumption_request_idx ON public.service_benefit_consumptions(establishment_id,request_id) WHERE request_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS package_consumption_sale_idx ON public.service_benefit_consumptions(sale_id);
CREATE INDEX IF NOT EXISTS package_consumption_item_idx ON public.service_benefit_consumptions(comanda_item_id);
CREATE INDEX IF NOT EXISTS customer_package_credits_service_idx ON public.customer_package_credits(service_id);
CREATE OR REPLACE FUNCTION public.guard_package_sales() RETURNS trigger LANGUAGE plpgsql SET search_path=public,pg_temp AS $$
BEGIN
 IF TG_OP='INSERT' AND (NEW.package_action IS NOT NULL OR NEW.package_credit_id IS NOT NULL OR NEW.commission_base_amount IS NOT NULL) THEN
  IF coalesce(current_setting('app.package_write',true),'')<>'on' OR NEW.package_action NOT IN ('purchase','redemption') OR NOT EXISTS(SELECT 1 FROM public.customer_package_credits c JOIN public.customer_packages p ON p.id=c.customer_package_id WHERE c.id=NEW.package_credit_id AND c.service_id=NEW.service_id AND c.establishment_id=NEW.establishment_id AND p.client_id=NEW.client_id) THEN RAISE EXCEPTION 'Use a operação protegida de pacotes'; END IF;
 ELSIF TG_OP<>'INSERT' THEN
  IF OLD.package_action IS NOT NULL AND coalesce(current_setting('app.package_write',true),'')<>'on' THEN RAISE EXCEPTION 'Gerencie esta venda na área de pacotes'; END IF;
  IF TG_OP='UPDATE' AND OLD.package_action IS NULL AND (NEW.package_action IS NOT NULL OR NEW.package_credit_id IS NOT NULL OR NEW.commission_base_amount IS NOT NULL) THEN RAISE EXCEPTION 'Venda não pode ser convertida em pacote'; END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
CREATE TRIGGER guard_package_sales BEFORE INSERT OR UPDATE OR DELETE ON public.sales FOR EACH ROW EXECUTE FUNCTION public.guard_package_sales();
CREATE OR REPLACE FUNCTION public.guard_package_commissions() RETURNS trigger LANGUAGE plpgsql SET search_path=public,pg_temp AS $$
DECLARE v_sale uuid;
BEGIN
 v_sale=CASE WHEN TG_OP='DELETE' THEN OLD.sale_id ELSE NEW.sale_id END;
 IF EXISTS(SELECT 1 FROM public.sales WHERE id=v_sale AND package_action IS NOT NULL) AND coalesce(current_setting('app.package_write',true),'')<>'on' THEN RAISE EXCEPTION 'Comissão de pacote possui histórico protegido'; END IF;
 IF TG_OP='UPDATE' AND OLD.sale_id IS DISTINCT FROM NEW.sale_id AND EXISTS(SELECT 1 FROM public.sales WHERE id=OLD.sale_id AND package_action IS NOT NULL) THEN RAISE EXCEPTION 'Comissão de pacote possui histórico protegido'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
CREATE TRIGGER guard_package_commissions BEFORE INSERT OR UPDATE OR DELETE ON public.sale_professionals FOR EACH ROW EXECUTE FUNCTION public.guard_package_commissions();
DO $$ DECLARE d text; BEGIN
 SELECT pg_get_functiondef(oid) INTO d FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='decrement_product_stock_on_sale';
 IF position('IF v_kind = ''product'' THEN' IN d)=0 THEN RAISE EXCEPTION 'Stock function changed'; END IF;
 EXECUTE replace(d,'IF v_kind = ''product'' THEN','IF v_kind = ''product'' AND NEW.package_action IS DISTINCT FROM ''purchase'' THEN');
 SELECT pg_get_functiondef(oid) INTO d FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='handle_sale_soft_delete';
 IF position('IF v_kind = ''product'' THEN' IN d)=0 THEN RAISE EXCEPTION 'Stock reversal function changed'; END IF;
 EXECUTE replace(d,'IF v_kind = ''product'' THEN','IF v_kind = ''product'' AND NEW.package_action IS DISTINCT FROM ''purchase'' THEN');
END $$;
CREATE OR REPLACE FUNCTION public.purchase_service_package(p_package uuid,p_client uuid,p_professional uuid,p_amount numeric,p_method text,p_request uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE p public.service_packages%rowtype; v_id uuid; it record; v_credit uuid; v_sale uuid; v_retail numeric; v_alloc numeric; v_sum numeric=0; v_count int; v_index int=0;
BEGIN
 SELECT * INTO p FROM public.service_packages WHERE id=p_package FOR UPDATE;
 IF NOT FOUND OR auth.uid() IS NULL OR NOT public.is_establishment_admin(p.establishment_id,auth.uid()) THEN RAISE EXCEPTION 'Sem permissão para vender pacotes'; END IF;
 IF p_request IS NULL THEN RAISE EXCEPTION 'Identificador da compra obrigatório'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('package-purchase:'||p.establishment_id::text||':'||p_request::text,0));
 SELECT id INTO v_id FROM public.customer_packages WHERE establishment_id=p.establishment_id AND request_id=p_request;
 IF FOUND THEN RETURN v_id; END IF;
 IF p.status<>'active' OR NOT EXISTS(SELECT 1 FROM public.clients WHERE id=p_client AND establishment_id=p.establishment_id) OR NOT EXISTS(SELECT 1 FROM public.professionals WHERE id=p_professional AND establishment_id=p.establishment_id AND active) THEN RAISE EXCEPTION 'Pacote, cliente ou profissional inválido'; END IF;
 IF p_amount IS NULL OR p_amount<0 OR p_amount::text IN ('NaN','Infinity','-Infinity') OR p_amount<>round(p_amount,2) OR p_method IS NULL OR p_method NOT IN ('Dinheiro','Pix','Transferência','Débito','Crédito') THEN RAISE EXCEPTION 'Informe valor e pagamento válidos'; END IF;
 IF EXISTS(SELECT 1 FROM public.service_package_items i JOIN public.services s ON s.id=i.service_id WHERE i.package_id=p.id AND (s.establishment_id<>p.establishment_id OR NOT coalesce(s.active,false))) THEN RAISE EXCEPTION 'O pacote contém um item inativo'; END IF;
 SELECT sum(s.price*i.quantity),count(*) INTO v_retail,v_count FROM public.service_package_items i JOIN public.services s ON s.id=i.service_id WHERE i.package_id=p.id;
 IF coalesce(v_count,0)=0 THEN RAISE EXCEPTION 'Pacote sem itens'; END IF;
 INSERT INTO public.customer_packages(establishment_id,client_id,package_id,amount_paid,starts_at,expires_at,created_by,request_id,name_snapshot) VALUES(p.establishment_id,p_client,p.id,p_amount,now(),now()+make_interval(days=>p.validity_days),auth.uid(),p_request,p.name) RETURNING id INTO v_id;
 PERFORM set_config('app.package_write','on',true);
 FOR it IN SELECT i.*,s.name,s.kind,s.price FROM public.service_package_items i JOIN public.services s ON s.id=i.service_id WHERE i.package_id=p.id ORDER BY i.id LOOP
  v_index=v_index+1;
  v_alloc=CASE WHEN v_index=v_count THEN p_amount-v_sum WHEN v_retail>0 THEN trunc(p_amount*it.price*it.quantity/v_retail,2) ELSE trunc(p_amount/v_count,2) END; v_sum=v_sum+v_alloc;
  INSERT INTO public.customer_package_credits(establishment_id,customer_package_id,service_id,contracted,name_snapshot,kind_snapshot,unit_price_snapshot) VALUES(p.establishment_id,v_id,it.service_id,it.quantity,it.name,it.kind,it.price) RETURNING id INTO v_credit;
  INSERT INTO public.sales(establishment_id,client_id,service_id,professional_id,amount,gross_amount,paid_now,net_amount,payment_method,sale_date,created_by_user_id,package_credit_id,package_action,commission_base_amount,notes) VALUES(p.establishment_id,p_client,it.service_id,p_professional,v_alloc,v_alloc,v_alloc,v_alloc,p_method,now(),auth.uid(),v_credit,'purchase',0,'Compra do pacote '||p.name||' · '||it.quantity||'× '||it.name) RETURNING id INTO v_sale;
  INSERT INTO public.sale_professionals(establishment_id,sale_id,professional_id,role,commission_percentage,commission_amount) VALUES(p.establishment_id,v_sale,p_professional,'solo',0,0);
 END LOOP;
 PERFORM set_config('app.package_write','off',true);
 RETURN v_id;
END $$;
CREATE OR REPLACE FUNCTION public.redeem_package_credit(p_credit uuid,p_professional uuid,p_request uuid,p_item uuid DEFAULT NULL) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE c public.customer_package_credits%rowtype; p public.customer_packages%rowtype; svc public.services%rowtype; prof public.professionals%rowtype; ci public.comanda_items%rowtype; co public.comandas%rowtype; v_id uuid; v_sale uuid; v_pct numeric; v_reference numeric;
BEGIN
 SELECT * INTO c FROM public.customer_package_credits WHERE id=p_credit;
 IF NOT FOUND OR auth.uid() IS NULL OR NOT public.is_establishment_admin(c.establishment_id,auth.uid()) THEN RAISE EXCEPTION 'Sem permissão para consumir pacotes'; END IF;
 IF p_request IS NULL THEN RAISE EXCEPTION 'Identificador do consumo obrigatório'; END IF;
 IF p_item IS NOT NULL THEN
  SELECT * INTO ci FROM public.comanda_items WHERE id=p_item AND establishment_id=c.establishment_id;
  SELECT * INTO co FROM public.comandas WHERE id=ci.comanda_id AND establishment_id=c.establishment_id FOR UPDATE;
  IF NOT FOUND OR co.status NOT IN ('open','awaiting_payment') THEN RAISE EXCEPTION 'Comanda indisponível'; END IF;
 END IF;
 SELECT * INTO p FROM public.customer_packages WHERE id=c.customer_package_id FOR UPDATE;
 SELECT id INTO v_id FROM public.service_benefit_consumptions WHERE establishment_id=c.establishment_id AND request_id=p_request;
 IF FOUND THEN RETURN v_id; END IF;
 SELECT * INTO c FROM public.customer_package_credits WHERE id=p_credit FOR UPDATE;
 IF p.status<>'active' OR now()<p.starts_at OR now()>=p.expires_at OR c.used>=c.contracted THEN RAISE EXCEPTION 'Pacote vencido, cancelado ou sem saldo'; END IF;
 SELECT * INTO svc FROM public.services WHERE id=c.service_id AND establishment_id=c.establishment_id FOR UPDATE;
 SELECT * INTO prof FROM public.professionals WHERE id=p_professional AND establishment_id=c.establishment_id AND active;
 IF NOT FOUND THEN RAISE EXCEPTION 'Selecione o profissional responsável'; END IF;
 IF p_item IS NOT NULL THEN
  SELECT * INTO ci FROM public.comanda_items WHERE id=p_item FOR UPDATE;
  IF ci.service_id IS DISTINCT FROM c.service_id OR ci.qty<>1 OR ci.payment_source<>'normal' OR ci.benefit_consumption_id IS NOT NULL OR co.client_id IS DISTINCT FROM p.client_id THEN RAISE EXCEPTION 'Item não corresponde ao pacote ou já consumido; use quantidade 1'; END IF;
 END IF;
 IF coalesce(c.kind_snapshot,svc.kind)='product' AND svc.stock_quantity<1 THEN RAISE EXCEPTION 'Produto sem estoque para entrega'; END IF;
 v_reference=coalesce(c.unit_price_snapshot,svc.price);
 v_pct=CASE WHEN coalesce(c.kind_snapshot,svc.kind)='product' OR prof.commission_type='fixed_daily' THEN 0 WHEN prof.commission_type='custom_percentage' THEN prof.custom_percentage ELSE svc.commission_solo END;
 PERFORM set_config('app.package_write','on',true);
 INSERT INTO public.sales(establishment_id,client_id,service_id,professional_id,amount,gross_amount,paid_now,net_amount,payment_method,sale_date,created_by_user_id,package_credit_id,package_action,commission_base_amount,notes) VALUES(c.establishment_id,p.client_id,c.service_id,p_professional,0,0,0,0,'Pacote',now(),auth.uid(),c.id,'redemption',v_reference,'Consumo do pacote '||coalesce(p.name_snapshot,'')||' · '||coalesce(c.name_snapshot,svc.name)) RETURNING id INTO v_sale;
 INSERT INTO public.sale_professionals(establishment_id,sale_id,professional_id,role,commission_percentage,commission_amount) VALUES(c.establishment_id,v_sale,p_professional,'solo',v_pct,round(v_reference*v_pct/100,2));
 INSERT INTO public.service_benefit_consumptions(establishment_id,client_id,service_id,benefit_type,package_credit_id,comanda_id,comanda_item_id,professional_id,reference_value,consumed_by,request_id,sale_id) VALUES(c.establishment_id,p.client_id,c.service_id,'package',c.id,co.id,p_item,p_professional,v_reference,auth.uid(),p_request,v_sale) RETURNING id INTO v_id;
 UPDATE public.customer_package_credits SET used=used+1 WHERE id=c.id;
 IF p_item IS NOT NULL THEN
  UPDATE public.comanda_items SET reference_unit_price=unit_price,unit_price=0,total=0,commission_amount=round(v_reference*v_pct/100,2),commission_percentage=v_pct,professional_id=p_professional,payment_source='package',benefit_consumption_id=v_id WHERE id=p_item;
  UPDATE public.comandas SET subtotal=(SELECT coalesce(sum(total),0) FROM public.comanda_items WHERE comanda_id=co.id),total=greatest(0,(SELECT coalesce(sum(total),0) FROM public.comanda_items WHERE comanda_id=co.id)-discount) WHERE id=co.id;
 END IF;
 PERFORM set_config('app.package_write','off',true);
 RETURN v_id;
END $$;
CREATE OR REPLACE FUNCTION public.reverse_package_consumption(p_consumption uuid,p_reason text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE u public.service_benefit_consumptions%rowtype; co_id uuid;
BEGIN
 SELECT * INTO u FROM public.service_benefit_consumptions WHERE id=p_consumption;
 IF NOT FOUND OR u.sale_id IS NULL OR u.benefit_type<>'package' OR auth.uid() IS NULL OR NOT public.is_establishment_admin(u.establishment_id,auth.uid()) THEN RAISE EXCEPTION 'Sem permissão para estornar consumo'; END IF;
 IF p_reason IS NULL OR length(trim(p_reason))<3 THEN RAISE EXCEPTION 'Informe o motivo do estorno'; END IF;
 IF u.comanda_id IS NOT NULL THEN PERFORM 1 FROM public.comandas WHERE id=u.comanda_id FOR UPDATE; END IF;
 PERFORM 1 FROM public.customer_packages p JOIN public.customer_package_credits c ON c.customer_package_id=p.id WHERE c.id=u.package_credit_id FOR UPDATE OF p;
 SELECT * INTO u FROM public.service_benefit_consumptions WHERE id=p_consumption FOR UPDATE;
 IF u.reversed_at IS NOT NULL THEN RETURN; END IF;
 PERFORM set_config('app.package_write','on',true);
 UPDATE public.sales SET deleted_at=now(),deleted_by=auth.uid(),deleted_reason=p_reason WHERE id=u.sale_id AND deleted_at IS NULL;
 UPDATE public.customer_package_credits SET used=greatest(0,used-1) WHERE id=u.package_credit_id;
 UPDATE public.service_benefit_consumptions SET reversed_at=now(),reversed_by=auth.uid(),reversal_reason=trim(p_reason) WHERE id=u.id;
 UPDATE public.comanda_items SET unit_price=coalesce(reference_unit_price,0),total=qty*coalesce(reference_unit_price,0),commission_amount=qty*coalesce(reference_unit_price,0)*commission_percentage/100,payment_source='normal',benefit_consumption_id=NULL WHERE id=u.comanda_item_id;
 IF u.comanda_id IS NOT NULL AND EXISTS(SELECT 1 FROM public.comandas WHERE id=u.comanda_id AND status IN ('open','awaiting_payment')) THEN UPDATE public.comandas SET subtotal=(SELECT coalesce(sum(total),0) FROM public.comanda_items WHERE comanda_id=u.comanda_id),total=greatest(0,(SELECT coalesce(sum(total),0) FROM public.comanda_items WHERE comanda_id=u.comanda_id)-discount) WHERE id=u.comanda_id; END IF;
 INSERT INTO public.admin_actions_log(admin_user_id,action,target_establishment_id,details) VALUES(auth.uid(),'package.reverse_consumption',u.establishment_id,jsonb_build_object('consumption_id',u.id,'reason',p_reason));
 PERFORM set_config('app.package_write','off',true);
END $$;
CREATE OR REPLACE FUNCTION public.cancel_customer_package(p_package uuid,p_reason text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE p public.customer_packages%rowtype;
BEGIN
 SELECT * INTO p FROM public.customer_packages WHERE id=p_package FOR UPDATE;
 IF NOT FOUND OR p.request_id IS NULL OR auth.uid() IS NULL OR NOT public.is_establishment_admin(p.establishment_id,auth.uid()) THEN RAISE EXCEPTION 'Sem permissão para cancelar pacote'; END IF;
 IF p_reason IS NULL OR length(trim(p_reason))<3 THEN RAISE EXCEPTION 'Informe o motivo do cancelamento'; END IF;
 IF p.status='cancelled' THEN RETURN; END IF;
 IF EXISTS(SELECT 1 FROM public.customer_package_credits WHERE customer_package_id=p.id AND used>0) THEN RAISE EXCEPTION 'Estorne os consumos antes de cancelar a compra'; END IF;
 PERFORM set_config('app.package_write','on',true);
 UPDATE public.sales SET deleted_at=now(),deleted_by=auth.uid(),deleted_reason=p_reason WHERE package_action='purchase' AND package_credit_id IN (SELECT id FROM public.customer_package_credits WHERE customer_package_id=p.id) AND deleted_at IS NULL;
 UPDATE public.customer_packages SET status='cancelled' WHERE id=p.id;
 INSERT INTO public.admin_actions_log(admin_user_id,action,target_establishment_id,details) VALUES(auth.uid(),'package.cancel_purchase',p.establishment_id,jsonb_build_object('package_id',p.id,'reason',p_reason));
 PERFORM set_config('app.package_write','off',true);
END $$;
CREATE OR REPLACE FUNCTION public.guard_package_comanda_item() RETURNS trigger LANGUAGE plpgsql SET search_path=public,pg_temp AS $$
BEGIN
 IF TG_OP<>'INSERT' AND OLD.payment_source='package' AND EXISTS(SELECT 1 FROM public.service_benefit_consumptions WHERE id=OLD.benefit_consumption_id AND sale_id IS NOT NULL) AND coalesce(current_setting('app.package_write',true),'')<>'on' THEN RAISE EXCEPTION 'Estorne o consumo antes de alterar o item'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
CREATE TRIGGER guard_package_comanda_item BEFORE UPDATE OR DELETE ON public.comanda_items FOR EACH ROW EXECUTE FUNCTION public.guard_package_comanda_item();
CREATE OR REPLACE FUNCTION public.reverse_canceled_comanda_packages() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE u record;
BEGIN
 IF NEW.status='canceled' AND OLD.status IS DISTINCT FROM NEW.status THEN
 FOR u IN SELECT id FROM public.service_benefit_consumptions WHERE comanda_id=NEW.id AND benefit_type='package' AND sale_id IS NOT NULL AND reversed_at IS NULL LOOP PERFORM public.reverse_package_consumption(u.id,'Comanda cancelada'); END LOOP;
 END IF; RETURN NEW;
END $$;
CREATE TRIGGER reverse_canceled_comanda_packages AFTER UPDATE OF status ON public.comandas FOR EACH ROW EXECUTE FUNCTION public.reverse_canceled_comanda_packages();
DO $$ DECLARE d text; BEGIN
 SELECT pg_get_functiondef(oid) INTO d FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='recalculate_client_stats';
 IF position('s.appointment_id IS NULL AND s.sale_date <= now()' IN d)=0 THEN RAISE EXCEPTION 'CRM function changed'; END IF;
 EXECUTE replace(d,'s.appointment_id IS NULL AND s.sale_date <= now()','s.appointment_id IS NULL AND s.sale_date <= now() AND s.package_action IS DISTINCT FROM ''purchase'' AND NOT EXISTS(SELECT 1 FROM public.service_benefit_consumptions u JOIN public.comandas co ON co.id=u.comanda_id WHERE u.sale_id=s.id AND co.appointment_id IS NOT NULL)');
END $$;
REVOKE ALL ON FUNCTION public.purchase_service_package(uuid,uuid,uuid,numeric,text,uuid),public.redeem_package_credit(uuid,uuid,uuid,uuid),public.reverse_package_consumption(uuid,text),public.cancel_customer_package(uuid,text) FROM public,anon;
GRANT EXECUTE ON FUNCTION public.purchase_service_package(uuid,uuid,uuid,numeric,text,uuid),public.redeem_package_credit(uuid,uuid,uuid,uuid),public.reverse_package_consumption(uuid,text),public.cancel_customer_package(uuid,text) TO authenticated,service_role;