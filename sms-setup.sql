-- =====================================================
-- অর্ডার কনফার্মেশন SMS (Bulk SMS BD) — Supabase SQL Editor-এ একবার Run করুন
-- =====================================================
-- ধাপ ১: শুধু নিচের ৩টি জায়গা বদলান (১০–১২ নম্বর লাইনের ভেতরের লেখা)
--   YOUR_API_KEY   -> Bulk SMS BD থেকে পাওয়া API Key
--   YOUR_SENDER_ID -> Bulk SMS BD-তে অনুমোদিত Sender ID
-- ধাপ ২: পুরো ফাইল Run করুন। "Success" দেখালে ঠিক আছে।
--
-- নিরাপত্তা: API Key শুধু ডেটাবেসের গোপন টেবিলে থাকে। ওয়েবসাইট বা ব্রাউজার কখনো এটা দেখতে পায় না।
-- =====================================================

create extension if not exists pg_net with schema extensions;
create schema if not exists private;

create table if not exists private.sms_config (
  id int primary key default 1 check (id = 1),
  enabled boolean not null default true,
  api_key text,
  sender_id text,
  template text
);
alter table private.sms_config enable row level security;

insert into private.sms_config (id, enabled, api_key, sender_id, template)
values (
  1,
  true,
  'YOUR_API_KEY',
  'YOUR_SENDER_ID',
  'Dear {name}, your order {code} has been received. Total Tk {total}. We will call you shortly to confirm. - Yathiq Shop'
)
on conflict (id) do update
  set api_key = excluded.api_key,
      sender_id = excluded.sender_id,
      template = excluded.template,
      enabled = true;

create or replace function public.send_order_sms()
returns trigger
language plpgsql
security definer
set search_path = public, private
as $$
declare
  cfg private.sms_config;
  num text;
  msg text;
  mtype text;
begin
  -- অ্যাডমিনের হাতে-লেখা অর্ডারে SMS যাবে না
  if coalesce(new.code, '') like 'MAN-%' then return new; end if;

  select * into cfg from private.sms_config where id = 1;
  if not found or not cfg.enabled or coalesce(cfg.api_key, '') in ('', 'YOUR_API_KEY') then
    return new;
  end if;

  num := regexp_replace(coalesce(new.phone, ''), '\D', '', 'g');
  if num ~ '^01[0-9]{9}$' then num := '88' || num; end if;
  if num !~ '^8801[0-9]{9}$' then return new; end if;

  msg := cfg.template;
  msg := replace(msg, '{name}', coalesce(new.name, ''));
  msg := replace(msg, '{code}', coalesce(new.code, ''));
  msg := replace(msg, '{total}', coalesce(new.total, 0)::text);
  mtype := case when msg ~ '[^\x00-\x7F]' then 'unicode' else 'text' end;

  -- SMS-এ সমস্যা হলেও অর্ডার যেন সেভ হয়
  begin
    perform net.http_get(
      url := 'http://bulksmsbd.net/api/smsapi',
      params := jsonb_build_object(
        'api_key', cfg.api_key,
        'type', mtype,
        'number', num,
        'senderid', cfg.sender_id,
        'message', msg
      )
    );
  exception when others then
    null;
  end;
  return new;
end;
$$;

revoke all on function public.send_order_sms() from public, anon, authenticated;

drop trigger if exists order_sms on public.orders;
create trigger order_sms
  after insert on public.orders
  for each row execute function public.send_order_sms();

-- =====================================================
-- পরে দরকার হলে (আলাদা করে Run করুন):
--   SMS বন্ধ:        update private.sms_config set enabled = false where id = 1;
--   SMS চালু:        update private.sms_config set enabled = true where id = 1;
--   লেখা বদলানো:     update private.sms_config set template = 'Hi {name}, order {code} received. Total Tk {total}.' where id = 1;
--   SMS-এর রেজাল্ট দেখা:  select id, status_code, content from net._http_response order by id desc limit 5;
-- =====================================================
