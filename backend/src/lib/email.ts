import type { Env } from "../env";

export async function sendEmail(env: Env, to: string, subject: string, html: string) {
  if (!env.RESEND_API_KEY) {
    if (env.APP_ENV === "development") {
      console.log(`[dev email] to=${to} subject=${subject}\n${html}`);
      return;
    }
    throw new Error("Email delivery is not configured (RESEND_API_KEY)");
  }
  const res = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${env.RESEND_API_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify({ from: env.EMAIL_FROM ?? "Rabbit AI <no-reply@example.com>", to, subject, html }),
  });
  if (!res.ok) throw new Error(`Email provider returned ${res.status}`);
}
