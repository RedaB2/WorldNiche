-- Hosted Supabase only; enable Cron/pg_cron in Integrations first. Run as postgres.
-- Install after the migration. No credentials are embedded in scheduled jobs.
select cron.schedule('worldniche-retention', '17 3 * * *', $job$
 delete from wn_private.rate_events where happened_at < now()-interval '1 day';
 delete from wn_private.invites where expires_at < now() or revoked_at < now()-interval '1 day';
 delete from wn_private.reports where status='resolved' and resolved_at < now()-interval '90 days';
 do $passports$
 begin
   if to_regclass('wn_private.passport_links') is not null then
     delete from wn_private.passport_links where expires_at <= now();
   end if;
 end $passports$;
 do $reviews$
 begin
   if to_regclass('wn_private.travel_review_reports') is not null then
     delete from wn_private.travel_review_reports where resolved_at < now()-interval '90 days';
   end if;
 end $reviews$;
 do $discovery$
 begin
   if to_regclass('wn_private.where_next') is not null then
     update wn_private.where_next set fingerprint=null,claim=null,countries=null,expires_at=null
       where expires_at <= now();
     delete from wn_private.where_next_charges where charged_at <= now()-interval '24 hours';
   end if;
 end $discovery$;
$job$);
-- Verify through cron.job and cron.job_run_details. Alert on failed runs.
