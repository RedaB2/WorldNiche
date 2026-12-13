-- Run separately only after the owner authorizes public access and the
-- privacy and logging checks in docs/passport-sharing.md are complete.
begin;
grant execute on function public.passport_link_preview(text) to anon, authenticated;
grant execute on function wn_private.create_passport_link(uuid,text[],text,text,text),
  public.create_passport_link(uuid,text[],text,text,text) to authenticated;
notify pgrst, 'reload schema';
commit;
