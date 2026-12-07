CREATE OR REPLACE FUNCTION public.validate_service_benefit_tenant()
 RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public'
AS $function$
DECLARE expected uuid; sid uuid;
BEGIN
 CASE TG_TABLE_NAME
 WHEN 'service_package_items' THEN SELECT establishment_id INTO expected FROM service_packages WHERE id=NEW.package_id;
 WHEN 'customer_packages' THEN SELECT establishment_id INTO expected FROM clients WHERE id=NEW.client_id;
 WHEN 'customer_package_credits' THEN SELECT establishment_id INTO expected FROM customer_packages WHERE id=NEW.customer_package_id;
 WHEN 'customer_subscription_plan_items' THEN SELECT establishment_id INTO expected FROM customer_subscription_plans WHERE id=NEW.plan_id;
 WHEN 'customer_service_subscriptions' THEN SELECT establishment_id INTO expected FROM clients WHERE id=NEW.client_id;
 WHEN 'customer_subscription_cycles' THEN SELECT establishment_id INTO expected FROM customer_service_subscriptions WHERE id=NEW.subscription_id;
 WHEN 'customer_subscription_credits' THEN SELECT establishment_id INTO expected FROM customer_subscription_cycles WHERE id=NEW.cycle_id;
 WHEN 'service_benefit_consumptions' THEN SELECT establishment_id INTO expected FROM clients WHERE id=NEW.client_id;
 END CASE;
 IF expected IS NULL OR expected <> NEW.establishment_id THEN RAISE EXCEPTION 'Referência entre estabelecimentos não permitida'; END IF;
 IF TG_TABLE_NAME IN ('service_package_items','customer_package_credits','customer_subscription_plan_items','customer_subscription_credits','service_benefit_consumptions') THEN
   sid := (to_jsonb(NEW)->>'service_id')::uuid;
   IF sid IS NOT NULL AND NOT EXISTS(SELECT 1 FROM services WHERE id=sid AND establishment_id=NEW.establishment_id) THEN
     RAISE EXCEPTION 'Serviço de outro estabelecimento';
   END IF;
 END IF;
 RETURN NEW;
END $function$;