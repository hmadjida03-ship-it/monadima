# إعداد الإشعارات اليومية

إعدادات Supabase العامة موجودة في `index.html`. المفتاح `sb_publishable_...` مخصص للواجهة، ولا تضعوا مفاتيح `service_role` أو مفاتيح سرية في ملفات الموقع.

## إعداد مشروع Supabase

1. من **Authentication → Sign In / Providers** فعّلوا **Anonymous Sign-Ins**.
   وكذلك فعّلوا **Email** و**Enable email/password sign-in** لحفظ النسخ السحابية.
2. ثبّتوا Supabase CLI، ثم سجّلوا الدخول واربطوا المشروع:

   ```sh
   supabase login
   supabase link --project-ref dytegaiajlaqoypxbcpw
   supabase db push
   supabase functions deploy daily-push --no-verify-jwt
   ```

3. أنشئوا قيمة عشوائية طويلة لـ `CRON_SECRET` وأضيفوها كـ Edge Function Secret:

   ```sh
   supabase secrets set --project-ref dytegaiajlaqoypxbcpw CRON_SECRET=<random-secret>
   ```

   لا تضعوا هذه القيمة في المستودع أو في الواجهة.

4. فعّلوا `pg_cron` و`pg_net` و`supabase_vault` من **Database → Extensions**، ثم شغّلوا مرة واحدة في SQL Editor مع استبدال `YOUR_CRON_SECRET` بقيمة الخطوة السابقة:

   ```sql
   select vault.create_secret('YOUR_CRON_SECRET', 'munadhama_cron_secret');

   select cron.schedule(
     'munadhama-daily-push',
     '* * * * *',
     $job$
       select net.http_post(
         url := 'https://dytegaiajlaqoypxbcpw.supabase.co/functions/v1/daily-push',
         headers := jsonb_build_object(
           'Content-Type', 'application/json',
           'x-cron-secret',
           (select decrypted_secret
            from vault.decrypted_secrets
            where name = 'munadhama_cron_secret')
         ),
         body := '{}'::jsonb
       );
     $job$
   );
   ```

   خزنوا السر في Vault، ولا تضعوه مباشرة داخل تعريف مهمة Cron.

بعدها ثبّتوا التطبيق وافتحوا **راحتي → إشعار يومي** لاختيار الوقت والسماح بالإشعارات. يُنشأ مفتاح Web Push الخاص تلقائياً في جدول محمي لا يمكن للواجهة قراءته. على iPhone/iPad يجب إضافة التطبيق إلى الشاشة الرئيسية قبل السماح بإشعارات الويب.
