\set ON_ERROR_STOP on
BEGIN;
-- Exact deployed function bodies, cloned against temporary tables only.
DO $$
DECLARE tbl text; fn text; d text;
BEGIN
 FOREACH fn IN ARRAY ARRAY['save_service_package(uuid,text,text,numeric,integer,jsonb,uuid,text)','purchase_service_package(uuid,uuid,uuid,numeric,text,uuid)','redeem_package_credit(uuid,uuid,uuid,uuid)','reverse_package_consumption(uuid,text)','cancel_customer_package(uuid,text)'] LOOP
  ASSERT has_function_privilege('authenticated','public.'||fn,'EXECUTE'),'RPC autenticada deve ter acesso';
  ASSERT NOT has_function_privilege('anon','public.'||fn,'EXECUTE'),'Anônimo não pode executar pacotes';
 END LOOP;
 FOREACH tbl IN ARRAY ARRAY['profiles','establishment_users','services','professionals','clients','service_packages','service_package_items','customer_packages','customer_package_credits','sales','sale_professionals','service_benefit_consumptions','comandas','comanda_items','cash_flow_entries','goals','admin_actions_log','appointments'] LOOP
  EXECUTE format('CREATE TEMP TABLE %I (LIKE public.%I INCLUDING DEFAULTS)',tbl,tbl);
  IF tbl IN ('profiles','establishment_users') THEN EXECUTE format('INSERT INTO pg_temp.%I SELECT * FROM public.%I',tbl,tbl); END IF;
 END LOOP;
 FOREACH fn IN ARRAY ARRAY['is_establishment_admin(uuid,uuid)','is_establishment_member(uuid,uuid)','recalculate_client_stats(uuid)','refresh_client_stats_trigger()','decrement_product_stock_on_sale()','handle_sale_soft_delete()','sync_sale_to_cash_flow()','guard_package_sales()','guard_package_commissions()','guard_package_comanda_item()','save_service_package(uuid,text,text,numeric,integer,jsonb,uuid,text)','purchase_service_package(uuid,uuid,uuid,numeric,text,uuid)','redeem_package_credit(uuid,uuid,uuid,uuid)','reverse_package_consumption(uuid,text)','cancel_customer_package(uuid,text)','reverse_canceled_comanda_packages()','consume_service_benefit(uuid,uuid,text,uuid,uuid,uuid,uuid,numeric)'] LOOP
  d=pg_get_functiondef(('public.'||fn)::regprocedure);
  d=replace(d,'auth.uid()','nullif(current_setting(''request.jwt.claim.sub'',true),'''')::uuid');
  d=replace(d,'public.','pg_temp.');
  d=regexp_replace(d,'SET search_path TO [^\n]*','SET search_path TO pg_temp, public');
  EXECUTE d;
 END LOOP;
END $$;
CREATE FUNCTION pg_temp.refund_client_credit(text,uuid) RETURNS void LANGUAGE sql AS $$ SELECT $$;
CREATE TRIGGER stock AFTER INSERT ON pg_temp.sales FOR EACH ROW EXECUTE FUNCTION pg_temp.decrement_product_stock_on_sale();
CREATE TRIGGER sale_soft_delete AFTER UPDATE ON pg_temp.sales FOR EACH ROW WHEN (NEW.deleted_at IS NOT NULL AND OLD.deleted_at IS NULL) EXECUTE FUNCTION pg_temp.handle_sale_soft_delete();
CREATE TRIGGER cash AFTER INSERT OR UPDATE OR DELETE ON pg_temp.sales FOR EACH ROW EXECUTE FUNCTION pg_temp.sync_sale_to_cash_flow();
CREATE TRIGGER stats AFTER INSERT OR UPDATE OR DELETE ON pg_temp.sales FOR EACH ROW EXECUTE FUNCTION pg_temp.refresh_client_stats_trigger();
CREATE TRIGGER protect_sales BEFORE INSERT OR UPDATE OR DELETE ON pg_temp.sales FOR EACH ROW EXECUTE FUNCTION pg_temp.guard_package_sales();
CREATE TRIGGER protect_commissions BEFORE INSERT OR UPDATE OR DELETE ON pg_temp.sale_professionals FOR EACH ROW EXECUTE FUNCTION pg_temp.guard_package_commissions();
CREATE TRIGGER protect_comanda_items BEFORE UPDATE OR DELETE ON pg_temp.comanda_items FOR EACH ROW EXECUTE FUNCTION pg_temp.guard_package_comanda_item();
CREATE TRIGGER cancel_comanda_packages AFTER UPDATE OF status ON pg_temp.comandas FOR EACH ROW EXECUTE FUNCTION pg_temp.reverse_canceled_comanda_packages();
SET LOCAL search_path=pg_temp,public;
DO $$
DECLARE e uuid; actor uuid; hair uuid; nail uuid; skin uuid; product uuid; client uuid; professional uuid; pack uuid; purchase uuid; credit uuid; product_credit uuid; consumed uuid; product_use uuid; req uuid=gen_random_uuid(); use_req uuid=gen_random_uuid(); co uuid; ci uuid; rejected boolean;
BEGIN
 SELECT id,user_id INTO e,actor FROM pg_temp.profiles ORDER BY created_at LIMIT 1;
 IF e IS NULL THEN RAISE EXCEPTION 'Teste requer um salão existente'; END IF;
 PERFORM set_config('request.jwt.claim.sub',actor::text,true);
 INSERT INTO pg_temp.services(establishment_id,name,price,kind,commission_solo,active) VALUES(e,'Teste pacote cabelo',100,'service',40,true) RETURNING id INTO hair;
 INSERT INTO pg_temp.services(establishment_id,name,price,kind,commission_solo,active) VALUES(e,'Teste pacote unha',30,'service',40,true) RETURNING id INTO nail;
 INSERT INTO pg_temp.services(establishment_id,name,price,kind,commission_solo,active) VALUES(e,'Teste pacote pele',80,'service',40,true) RETURNING id INTO skin;
 INSERT INTO pg_temp.services(establishment_id,name,price,kind,stock_quantity,active) VALUES(e,'Teste pacote produto',50,'product',3,true) RETURNING id INTO product;
 INSERT INTO pg_temp.professionals(establishment_id,name,commission_type,custom_percentage,active,calendar_color) VALUES(e,'Profissional teste pacotes','custom_percentage',40,true,'#22C55E') RETURNING id INTO professional;
 INSERT INTO pg_temp.clients(establishment_id,name) VALUES(e,'Cliente teste pacotes') RETURNING id INTO client;
 pack=pg_temp.save_service_package(e,'Teste combo '||req::text,'',250,90,jsonb_build_array(jsonb_build_object('service_id',hair,'quantity',2),jsonb_build_object('service_id',nail,'quantity',1),jsonb_build_object('service_id',skin,'quantity',1),jsonb_build_object('service_id',product,'quantity',1)));
 purchase=pg_temp.purchase_service_package(pack,client,professional,250,'Pix',req);
 ASSERT pg_temp.purchase_service_package(pack,client,professional,250,'Pix',req)=purchase,'Retry da compra deve retornar a mesma compra';
 ASSERT (SELECT sum(amount) FROM pg_temp.sales s JOIN pg_temp.customer_package_credits c ON c.id=s.package_credit_id WHERE c.customer_package_id=purchase)=250,'Preço do combo deve ser R$250';
 ASSERT (SELECT stock_quantity FROM pg_temp.services WHERE id=product)=3,'Produto não deve baixar na compra';
 ASSERT (SELECT sum(sp.commission_amount) FROM pg_temp.sale_professionals sp JOIN pg_temp.sales s ON s.id=sp.sale_id JOIN pg_temp.customer_package_credits c ON c.id=s.package_credit_id WHERE c.customer_package_id=purchase)=0,'Comissão não nasce na compra';
 ASSERT (SELECT visit_count FROM pg_temp.clients WHERE id=client)=0,'Compra de pacote não é atendimento';
 SELECT id INTO credit FROM pg_temp.customer_package_credits WHERE customer_package_id=purchase AND service_id=hair;
 SELECT id INTO product_credit FROM pg_temp.customer_package_credits WHERE customer_package_id=purchase AND service_id=product;
 UPDATE pg_temp.services SET price=999 WHERE id=hair;
 consumed=pg_temp.redeem_package_credit(credit,professional,use_req);
 ASSERT pg_temp.redeem_package_credit(credit,professional,use_req)=consumed,'Retry do consumo deve ser idempotente';
 ASSERT (SELECT used FROM pg_temp.customer_package_credits WHERE id=credit)=1,'Um consumo deve usar uma sessão';
 ASSERT (SELECT reference_value FROM pg_temp.service_benefit_consumptions WHERE id=consumed)=100,'Preço avulso contratado deve permanecer R$100';
 ASSERT (SELECT sp.commission_amount FROM pg_temp.sale_professionals sp JOIN pg_temp.service_benefit_consumptions u ON u.sale_id=sp.sale_id WHERE u.id=consumed)=40,'Comissão deve ser 40% de R$100, não do combo com desconto';
 ASSERT (SELECT sum(s.amount) FROM pg_temp.sales s JOIN pg_temp.customer_package_credits c ON c.id=s.package_credit_id WHERE c.customer_package_id=purchase AND s.deleted_at IS NULL)=250,'Consumo não deve duplicar receita';
 ASSERT (SELECT sum(cf.amount) FROM pg_temp.cash_flow_entries cf JOIN pg_temp.sales s ON s.id=cf.source_id JOIN pg_temp.customer_package_credits c ON c.id=s.package_credit_id WHERE c.customer_package_id=purchase AND cf.source='sale')=250,'Caixa deve registrar R$250 uma vez';
 product_use=pg_temp.redeem_package_credit(product_credit,professional,gen_random_uuid());
 ASSERT (SELECT stock_quantity FROM pg_temp.services WHERE id=product)=2,'Entrega deve baixar uma unidade';
 rejected=false; BEGIN PERFORM pg_temp.redeem_package_credit(product_credit,professional,gen_random_uuid()); EXCEPTION WHEN OTHERS THEN rejected=true; END;
 ASSERT rejected,'Saldo esgotado deve rejeitar outra retirada';
 PERFORM pg_temp.reverse_package_consumption(product_use,'Entrega desfeita');
 PERFORM pg_temp.reverse_package_consumption(product_use,'Entrega desfeita');
 ASSERT (SELECT stock_quantity FROM pg_temp.services WHERE id=product)=3,'Estorno deve devolver uma unidade uma única vez';
 ASSERT (SELECT used FROM pg_temp.customer_package_credits WHERE id=product_credit)=0,'Estorno deve recuperar saldo';
 rejected=false; BEGIN PERFORM pg_temp.cancel_customer_package(purchase,'Cancelamento de teste'); EXCEPTION WHEN OTHERS THEN rejected=true; END;
 ASSERT rejected,'Pacote consumido não deve ser cancelado sem estornos';
 rejected=false; BEGIN PERFORM pg_temp.consume_service_benefit(client,hair,'package',credit,NULL,NULL,professional,0); EXCEPTION WHEN OTHERS THEN rejected=true; END;
 ASSERT rejected,'Fluxo antigo não pode contornar consumo protegido';
 INSERT INTO pg_temp.comandas(establishment_id,client_id,status) VALUES(e,client,'open') RETURNING id INTO co;
 INSERT INTO pg_temp.comanda_items(establishment_id,comanda_id,kind,service_id,name,qty,unit_price,total,professional_id) VALUES(e,co,'service',hair,'Cabelo',1,100,100,professional) RETURNING id INTO ci;
 PERFORM pg_temp.redeem_package_credit(credit,professional,gen_random_uuid(),ci);
 ASSERT (SELECT total FROM pg_temp.comandas WHERE id=co)=0,'Comanda deve abater o serviço coberto';
 ASSERT (SELECT used FROM pg_temp.customer_package_credits WHERE id=credit)=2,'Segundo consumo usa o saldo restante';
 UPDATE pg_temp.comandas SET status='canceled' WHERE id=co;
 ASSERT (SELECT used FROM pg_temp.customer_package_credits WHERE id=credit)=1,'Cancelar comanda deve estornar só seu consumo';
 PERFORM pg_temp.reverse_package_consumption(consumed,'Serviço desfeito');
 PERFORM pg_temp.cancel_customer_package(purchase,'Cancelamento completo');
 ASSERT (SELECT status FROM pg_temp.customer_packages WHERE id=purchase)='cancelled','Compra deve ser cancelada';
 ASSERT (SELECT count(*) FROM pg_temp.sales s JOIN pg_temp.customer_package_credits c ON c.id=s.package_credit_id WHERE c.customer_package_id=purchase AND s.deleted_at IS NULL)=0,'Vendas devem ser estornadas';
 ASSERT (SELECT stock_quantity FROM pg_temp.services WHERE id=product)=3,'Cancelar compra não deve devolver produto não entregue';
 PERFORM set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 rejected=false; BEGIN PERFORM pg_temp.purchase_service_package(pack,client,professional,250,'Pix',gen_random_uuid()); EXCEPTION WHEN OTHERS THEN rejected=true; END;
 ASSERT rejected,'Outra conta não pode vender pacotes do salão';
 RAISE NOTICE 'Pacotes: compra, consumo, preço avulso, estoque, comanda, estornos e isolamento passaram';
END $$;
ROLLBACK;
