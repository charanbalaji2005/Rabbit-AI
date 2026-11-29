/**
 * Rabbit AI transactional emails. Table-based, inline-styled HTML that renders in Gmail, Outlook
 * and Apple Mail, with a plain-text alternative for every message.
 */

export const esc = (s: string) => s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

const BRAND = "linear-gradient(135deg,#6366F1 0%,#A855F7 55%,#14B8A6 100%)";

function layout(opts: { preheader: string; title: string; body: string; footer?: string }) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light only"><title>${esc(opts.title)}</title></head>
<body style="margin:0;padding:0;background:#F4F4F6;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#0A0A0C">
<span style="display:none!important;opacity:0;color:transparent;max-height:0;overflow:hidden">${esc(opts.preheader)}</span>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F4F4F6;padding:32px 12px">
<tr><td align="center">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:520px;background:#FFFFFF;border-radius:24px;overflow:hidden;border:1px solid #E7E5E4">
<tr><td style="background:${BRAND};background-color:#7C3AED;height:6px;line-height:6px;font-size:0">&nbsp;</td></tr>
<tr><td style="padding:28px 32px 8px">
<table role="presentation" cellpadding="0" cellspacing="0"><tr>
<td style="width:36px;height:36px;border-radius:18px;background:${BRAND};background-color:#7C3AED;text-align:center;font-size:18px;line-height:36px;color:#fff">🐰</td>
<td style="padding-left:10px;font-size:17px;font-weight:700;letter-spacing:-0.2px">Rabbit AI</td>
</tr></table>
</td></tr>
<tr><td style="padding:8px 32px 28px">${opts.body}</td></tr>
<tr><td style="padding:18px 32px 26px;border-top:1px solid #F0EFED;font-size:12px;line-height:1.6;color:#78716C">
${opts.footer ?? "You’re receiving this because of activity on your Rabbit AI account."}
</td></tr>
</table>
</td></tr></table></body></html>`;
}

const h1 = (t: string) => `<h1 style="margin:12px 0 10px;font-size:24px;line-height:1.25;letter-spacing:-0.5px">${t}</h1>`;
const p = (t: string) => `<p style="margin:0 0 14px;font-size:15px;line-height:1.6;color:#3F3F46">${t}</p>`;
const button = (label: string, href: string) =>
  `<table role="presentation" cellpadding="0" cellspacing="0" style="margin:8px 0 18px"><tr><td style="border-radius:999px;background:${BRAND};background-color:#7C3AED">
<a href="${esc(href)}" style="display:inline-block;padding:13px 26px;font-size:15px;font-weight:700;color:#FFFFFF;text-decoration:none;border-radius:999px">${esc(label)}</a></td></tr></table>`;

export function otpEmail(code: string, purpose: "email-verification" | "sign-in" | "forget-password" | "change-email") {
  const what = {
    "email-verification": "confirm your email and finish creating your Rabbit AI account",
    "sign-in": "sign in to Rabbit AI",
    "forget-password": "reset your Rabbit AI password",
    "change-email": "confirm your new email address",
  }[purpose];
  const digits = code.split("").map((d) =>
    `<td style="width:44px;height:54px;border-radius:12px;background:#F4F3FF;border:1px solid #DDD6FE;text-align:center;font-size:26px;font-weight:800;color:#4C1D95;font-family:'SF Mono',Menlo,Consolas,monospace">${esc(d)}</td><td style="width:8px"></td>`).join("");
  const subject = `${code} is your Rabbit AI code`;
  const html = layout({
    preheader: `Your code is ${code}. It expires in 10 minutes.`,
    title: subject,
    body: `${h1("Your verification code")}${p(`Enter this code in the app to ${what}.`)}
<table role="presentation" cellpadding="0" cellspacing="0" style="margin:6px 0 18px"><tr>${digits}</tr></table>
${p("It expires in <strong>10 minutes</strong> and can be used once.")}
${p("Didn’t ask for this? You can ignore this email; nobody can use the code without access to your inbox.")}`,
    footer: "For your security, Rabbit AI will never ask you for this code by phone, chat or email.",
  });
  const text = `Your Rabbit AI code is ${code}\n\nEnter it in the app to ${what}. It expires in 10 minutes and can be used once.\n\nDidn't ask for this? Ignore this email.`;
  return { subject, html, text };
}

export function welcomeEmail(name: string, appUrl: string) {
  const first = esc((name.trim().split(/\s+/)[0] || "there").slice(0, 40));
  const subject = "Welcome to Rabbit AI 🐰";
  const tip = (icon: string, title: string, body: string) => `<tr><td style="padding:0 0 12px"><table role="presentation" cellpadding="0" cellspacing="0"><tr>
<td style="width:36px;vertical-align:top;font-size:20px">${icon}</td>
<td style="font-size:14px;line-height:1.5;color:#3F3F46"><strong style="color:#0A0A0C">${title}</strong><br>${body}</td></tr></table></td></tr>`;
  const html = layout({
    preheader: "Your account is ready. Here’s how to get the most out of it.",
    title: subject,
    body: `${h1(`Welcome, ${first}!`)}${p("Your Rabbit AI account is ready. Here’s what you can do first:")}
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:4px 0 8px">
${tip("💬", "Chat free", "Every day you get free messages on top Groq and Gemini models. No card needed.")}
${tip("🧠", "Build an agent", "Give it instructions and knowledge; it learns from your feedback and gets better.")}
${tip("🔑", "Bring your own keys", "Connect OpenAI, Anthropic, Gemini and more. Keys are encrypted.")}
${tip("🔒", "Keep chats private", "Lock chats behind a PIN, go incognito, and share read-only links only when you choose.")}
</table>
${button("Open Rabbit AI", appUrl)}
${p("Questions or ideas? Just reply to this email.")}`,
  });
  const text = `Welcome, ${name.trim().split(/\s+/)[0] || "there"}!\n\nYour Rabbit AI account is ready.\n\n- Chat free every day on Groq and Gemini models\n- Build agents that learn from your feedback\n- Bring your own keys (encrypted)\n- Lock chats, go incognito, share read-only links\n\nOpen Rabbit AI: ${appUrl}`;
  return { subject, html, text };
}

/** Product update. [body] is plain text: blank lines start paragraphs, "- " lines become bullets. */
export function updateEmail(subject: string, body: string, opts: { name: string; ctaLabel?: string; ctaUrl?: string; unsubscribeUrl: string }) {
  const blocks = body.trim().split(/\n{2,}/).map((block) => {
    const lines = block.split("\n");
    if (lines.every((l) => /^\s*[-•]\s+/.test(l))) {
      return `<ul style="margin:0 0 14px;padding-left:20px;font-size:15px;line-height:1.6;color:#3F3F46">${lines.map((l) => `<li style="margin:0 0 4px">${esc(l.replace(/^\s*[-•]\s+/, ""))}</li>`).join("")}</ul>`;
    }
    return p(esc(block).replace(/\n/g, "<br>"));
  }).join("");
  const first = esc((opts.name.trim().split(/\s+/)[0] || "there").slice(0, 40));
  const html = layout({
    preheader: body.trim().replace(/\s+/g, " ").slice(0, 120),
    title: subject,
    body: `${p(`Hi ${first},`)}${h1(esc(subject))}${blocks}${opts.ctaUrl ? button(opts.ctaLabel || "See what’s new", opts.ctaUrl) : ""}`,
    footer: `You’re receiving product updates because you have a Rabbit AI account. <a href="${esc(opts.unsubscribeUrl)}" style="color:#7C3AED">Unsubscribe from updates</a>. Account and security emails will still be sent.`,
  });
  const text = `Hi ${opts.name.trim().split(/\s+/)[0] || "there"},\n\n${subject}\n\n${body.trim()}\n\n${opts.ctaUrl ? `${opts.ctaLabel || "See what's new"}: ${opts.ctaUrl}\n\n` : ""}Unsubscribe from updates: ${opts.unsubscribeUrl}`;
  return { subject, html, text };
}

export function resetPasswordEmail(name: string, url: string) {
  const subject = "Reset your Rabbit AI password";
  const html = layout({
    preheader: "Use this link to choose a new password. It expires in one hour.",
    title: subject,
    body: `${h1("Reset your password")}${p(`Hi ${esc(name.trim().split(/\s+/)[0] || "there")}, use the button below to choose a new password. The link expires in one hour.`)}
${button("Choose a new password", url)}${p("If you didn’t ask for this, you can ignore this email. Your password won’t change.")}`,
  });
  return { subject, html, text: `Reset your Rabbit AI password: ${url}\n\nThe link expires in one hour. If you didn't ask for this, ignore this email.` };
}
