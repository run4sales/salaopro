CREATE OR REPLACE FUNCTION public.save_service_package(p_establishment uuid, p_name text, p_description text, p_price numeric, p_validity_days integer, p_items jsonb, p_package uuid DEFAULT NULL, p_status text DEFAULT 'active') RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid; v_item jsonb; v_count integer;
BEGIN
 IF auth.uid() IS NULL OR NOT public.is_establishment_admin(p_establishment, auth.uid()) THEN RAISE EXCEPTION 'Sem permissão para gerenciar pacotes'; END IF;
 IF p_name IS NULL OR length(trim(p_name)) NOT BETWEEN 1 AND 120 OR p_price IS NULL OR p_price < 0 OR p_price::text IN ('NaN','Infinity','-Infinity') OR p_validity_days IS NULL OR p_validity_days < 1 OR p_status IS NULL OR p_status NOT IN ('active','inactive') THEN RAISE EXCEPTION 'Informe nome, valor e validade válidos'; END IF;
 IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) < 1 OR jsonb_array_length(p_items)>100 THEN RAISE EXCEPTION 'Adicione pelo menos um item ao pacote'; END IF;
 SELECT count(DISTINCT x->>'service_id') INTO v_count FROM jsonb_array_elements(p_items) x;
 IF v_count <> jsonb_array_length(p_items) THEN RAISE EXCEPTION 'Itens repetidos no pacote'; END IF;
 FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
  IF (v_item->>'quantity') IS NULL OR (v_item->>'quantity')::numeric <> trunc((v_item->>'quantity')::numeric) OR (v_item->>'quantity')::integer NOT BETWEEN 1 AND 999 THEN RAISE EXCEPTION 'Quantidade inválida'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.services WHERE id=(v_item->>'service_id')::uuid AND establishment_id=p_establishment AND kind IN ('service','product')) THEN RAISE EXCEPTION 'Item não pertence ao salão'; END IF;
 END LOOP;
 IF p_package IS NULL THEN
  INSERT INTO public.service_packages(establishment_id,name,description,price,validity_days,status) VALUES(p_establishment,trim(p_name),nullif(trim(p_description),''),round(p_price,2),p_validity_days,p_status) RETURNING id INTO v_id;
 ELSE
  SELECT id INTO v_id FROM public.service_packages WHERE id=p_package AND establishment_id=p_establishment FOR UPDATE;
  IF v_id IS NULL THEN RAISE EXCEPTION 'Pacote não encontrado'; END IF;
  UPDATE public.service_packages SET name=trim(p_name),description=nullif(trim(p_description),''),price=round(p_price,2),validity_days=p_validity_days,status=p_status,updated_at=now() WHERE id=v_id;
  DELETE FROM public.service_package_items WHERE package_id=v_id AND establishment_id=p_establishment;
 END IF;
 INSERT INTO public.service_package_items(establishment_id,package_id,service_id,quantity) SELECT p_establishment,v_id,(x->>'service_id')::uuid,(x->>'quantity')::integer FROM jsonb_array_elements(p_items) x;
 RETURN v_id;
END $$;
REVOKE ALL ON FUNCTION public.save_service_package(uuid,text,text,numeric,integer,jsonb,uuid,text) FROM public,anon;
GRANT EXECUTE ON FUNCTION public.save_service_package(uuid,text,text,numeric,integer,jsonb,uuid,text) TO authenticated,service_role;
CREATE INDEX IF NOT EXISTS service_packages_establishment_created_idx ON public.service_packages(establishment_id,created_at DESC);
CREATE INDEX IF NOT EXISTS service_package_items_service_idx ON public.service_package_items(service_id);