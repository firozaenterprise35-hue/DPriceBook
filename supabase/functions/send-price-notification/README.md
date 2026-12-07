# send-price-notification — Edge Function

`public.notifications`-এ নতুন সারি এলে সংশ্লিষ্ট রোলের ডিভাইসে FCM push পাঠায়।

## Deploy (আপনি নিজে করবেন)

```bash
supabase login
supabase link --project-ref YOUR-PROJECT-REF
supabase functions deploy send-price-notification
supabase secrets set FCM_SERVICE_ACCOUNT='<Firebase service-account JSON এক লাইনে>'
supabase secrets set SUPABASE_URL='https://YOUR-PROJECT-REF.supabase.co'
supabase secrets set SUPABASE_SERVICE_ROLE_KEY='<service_role key>'
```

Firebase service-account JSON পাবেন: Firebase Console → Project settings → Service accounts → Generate new private key। এই JSON কখনো কোডে বা git-এ দেবেন না — শুধু secret হিসেবে।

## Webhook (Database → Function)

Supabase Dashboard → Database → Webhooks → Create webhook:
- Table: `notifications`, Events: INSERT
- Type: HTTP Request, Method: POST
- URL: `https://YOUR-PROJECT-REF.supabase.co/functions/v1/send-price-notification`
- HTTP Headers: `Authorization: Bearer <service_role key>` এবং `Content-Type: application/json`
- Body: `{"notification_id": "{{ record.id }}"}`

## পরীক্ষা

```bash
curl -X POST https://YOUR-PROJECT-REF.supabase.co/functions/v1/send-price-notification \
  -H "Authorization: Bearer <anon key>" \
  -H "Content-Type: application/json" \
  -d '{"notification_id": "<একটি notifications সারির id>"}'
```

ফেরত: `{"sent": 1, "failed": 0}` হলে push গেছে। `sent: 0, reason: "no tokens"` মানে ওই রোলের কোনো ডিভাইসে এখনো FCM token সংরক্ষণ হয়নি (অ্যাপে লগইন করলে token জমা হয়)।
