-- Conflict rule, corrected: the outcome depends only on when each change was made on its device,
-- never on which device reached the server first.
--
-- Before this file a deletion was accepted without looking at its time. A device that deleted a record
-- while offline could therefore remove a newer edit made on another device ("stale delete"), and an
-- edit made after a deletion was refused if the deletion had arrived first.
--
--   * the latest event wins, whether it is an edit (updated_at) or a deletion (tombstoned_at)
--   * an older event is ignored, and the app that sent it sees the stored row in the reply
--   * at exactly the same moment the deletion wins
--   * a newer edit of a deleted record brings it back (the app sends tombstoned_at = null);
--     an older copy on another device still cannot
--
-- Only the function changes. The triggers already call it, so existing tables and rows are untouched.
create or replace function public.pd_accept_write() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.user_id := auth.uid();
    new.version := 1;
    new.server_updated_at := clock_timestamp();
    return new;
  end if;
  new.user_id := old.user_id;
  if old.tombstoned_at is not null and
     (new.tombstoned_at is not null or new.updated_at <= greatest(old.updated_at, old.tombstoned_at)) then
    return old;                                   -- already deleted, and this is not a newer edit
  end if;
  if least(new.updated_at, new.tombstoned_at) < old.updated_at then
    return old;                                   -- an older edit or an older deletion loses
  end if;
  new.version := old.version + 1;
  new.server_updated_at := clock_timestamp();
  return new;
end $$;
