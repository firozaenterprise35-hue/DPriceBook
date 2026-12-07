// ============================================================
// Firoza PriceBook — Supabase Edge Function: send-price-notification
// (FCM push: notifications টেবিলের সারি → সংশ্লিষ্ট রোলের ডিভাইসে)
//
// কীভাবে কাজ করে:
//  1. public.notifications-এ নতুন সারি এলে Database Webhook
//     (বা অ্যাপ) এই ফাংশনকে POST করে { notification_id } পাঠায়।
//  2. ফাংশনটি সারিটি পড়ে (service-role key দিয়ে), role_target
//     দেখে ওই রোলের ব্যবহারকারীদের push_tokens খুঁজে বের করে,
//     আর Firebase Admin দিয়ে FCM পাঠায়।
//  3. Retailer সারিতে DP থাকে না — NotificationService রিটেইলারের
//     জন্য আলাদা RP/MRP-শুধু সারি বানায়, তাই FCM-এও DP যায় না।
//
// সেটআপ (আপনাকে নিজে করতে হবে — README-এর "FCM push" অংশ দেখুন):
//  supabase functions deploy send-price-notification
//  supabase secrets set FCM_SERVICE_ACCOUNT='<service-account JSON এক লাইনে>'
//  supabase secrets set SUPABASE_URL='https://YOUR-PROJECT-REF.supabase.co'
//  supabase secrets set SUPABASE_SERVICE_ROLE_KEY='<service_role key>'
//  তারপর Dashboard > Database > Webhooks-এ notifications টেবিলের
//  INSERT-এ এই ফাংশনের URL বসান।
//
// এই ফাইলে কোনো key নেই — সব secret হিসেবে আসে। key ছাড়া ফাংশন
//  500 দিয়ে জানিয়ে দেবে FCM সেটআপ বাকি আছে।
// ============================================================
import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { initializeApp, cert, getApps } from "npm:firebase-admin@12/app";
import { getMessaging } from "npm:firebase-admin@12/messaging";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const FCM_JSON = Deno.env.get("FCM_SERVICE_ACCOUNT") ?? "";

function getFirebaseAdmin() {
  if (getApps().length > 0) return getApps()[0];
  if (FCM_JSON === "") {
    throw new Error("FCM_SERVICE_ACCOUNT secret বসানো হয়নি");
  }
  const serviceAccount = JSON.parse(FCM_JSON);
  return initializeApp({ credential: cert(serviceAccount) });
}

serve(async (req: Request) => {
  try {
    if (SUPABASE_URL === "" || SERVICE_KEY === "") {
      return new Response(
        JSON.stringify({ error: "Supabase secrets বসানো হয়নি" }),
        { status: 500, headers: { "Content-Type": "application/json" } },
      );
    }
    const body = await req.json().catch(() => ({}));
    const notificationId: string | undefined =
      body.notification_id ?? body?.record?.id;
    if (!notificationId) {
      return new Response(
        JSON.stringify({ error: "notification_id দিতে হবে" }),
        { status: 400, headers: { "Content-Type": "application/json" } },
      );
    }

    const supabase = createClient(SUPABASE_URL, SERVICE_KEY);
    const { data: note, error: noteError } = await supabase
      .from("notifications")
      .select("id, role_target, user_id, title, body, model_id, type")
      .eq("id", notificationId)
      .maybeSingle();
    if (noteError || !note) {
      return new Response(
        JSON.stringify({ error: "নোটিফিকেশন পাওয়া যায়নি" }),
        { status: 404, headers: { "Content-Type": "application/json" } },
      );
    }

    // কার কাছে যাবে: নির্দিষ্ট user_id থাকলে শুধু সে, নাহলে role_target
    // রোলের সবাই (role_target 'all' হলে সবাই)।
    let userIds: string[] = [];
    if (note.user_id) {
      userIds = [note.user_id as string];
    } else if (note.role_target === "all") {
      const { data } = await supabase.from("profiles").select("id");
      userIds = (data ?? []).map((r: { id: string }) => r.id);
    } else {
      const { data } = await supabase
        .from("profiles")
        .select("id")
        .eq("role", note.role_target);
      userIds = (data ?? []).map((r: { id: string }) => r.id);
    }
    if (userIds.length === 0) {
      return new Response(JSON.stringify({ sent: 0, reason: "no users" }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }

    const { data: tokens } = await supabase
      .from("push_tokens")
      .select("token")
      .in("user_id", userIds);
    const tokenList = (tokens ?? []).map((t: { token: string }) => t.token);
    if (tokenList.length === 0) {
      return new Response(JSON.stringify({ sent: 0, reason: "no tokens" }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }

    const app = getFirebaseAdmin();
    const result = await getMessaging(app).sendEachForMulticast({
      tokens: tokenList,
      notification: { title: note.title as string, body: note.body as string },
      data: {
        model_id: (note.model_id as string | null) ?? "",
        type: (note.type as string) ?? "price_change",
        notification_id: note.id as string,
      },
    });
    return new Response(
      JSON.stringify({
        sent: result.successCount,
        failed: result.failureCount,
      }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  } catch (e) {
    return new Response(JSON.stringify({ error: String(e) }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }
});
