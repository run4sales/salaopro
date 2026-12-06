DROP POLICY IF EXISTS "Plans readable by authenticated" ON public.subscription_plans;
CREATE POLICY "Plans readable by authenticated" ON public.subscription_plans
FOR SELECT TO authenticated
USING (
  active = true
  OR public.has_role((select auth.uid()), 'super_admin'::public.app_role)
  OR EXISTS (
    SELECT 1 FROM public.subscriptions s
    JOIN public.profiles p ON p.id = s.establishment_id
    WHERE (s.plan_id = subscription_plans.id OR s.pending_plan_id = subscription_plans.id)
      AND (p.user_id = (select auth.uid())
           OR EXISTS (SELECT 1 FROM public.establishment_users eu
                      WHERE eu.establishment_id = s.establishment_id
                        AND eu.user_id = (select auth.uid()) AND eu.active))
  )
);