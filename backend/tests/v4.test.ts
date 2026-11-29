import { strToU8, zipSync } from "fflate";
import { describe, expect, it } from "vitest";
import { parseCsv, parseXlsx, processUpload } from "../src/services/attachments";
import { issueUnlockToken, verifyUnlockToken, hashPin } from "../src/services/chat-lock";
import { shouldApply } from "../src/services/retrain";
import { formatFiles } from "../src/routes/chat";
import { ruleDecision } from "../src/services/tools";

describe("attachments", () => {
  it("parses CSV with quotes, commas and CRLF", () => {
    expect(parseCsv('name,notes\r\n"Doe, J","said ""hi"""\r\nAmy,ok\r\n')).toEqual([["name", "notes"], ["Doe, J", 'said "hi"'], ["Amy", "ok"]]);
  });
  it("reads XLSX shared strings, numbers and sparse cells", () => {
    const xlsx = zipSync({
      "xl/workbook.xml": strToU8('<workbook><sheets><sheet name="Sales" sheetId="1"/></sheets></workbook>'),
      "xl/sharedStrings.xml": strToU8("<sst><si><t>Region</t></si><si><t>Total</t></si><si><t>North &amp; East</t></si></sst>"),
      "xl/worksheets/sheet1.xml": strToU8('<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row><row r="2"><c r="A2" t="s"><v>2</v></c><c r="C2"><v>42</v></c></row></sheetData></worksheet>'),
    });
    expect(parseXlsx(xlsx).sheets).toEqual([{ name: "Sales", rows: [["Region", "Total"], ["North & East", "", "42"]] }]);
  });
  it("checks real content, not just the extension", async () => {
    await expect(processUpload("photo.png", strToU8("not an image"))).rejects.toThrow(/valid PNG/);
    await expect(processUpload("report.pdf", strToU8("hello"))).rejects.toThrow(/valid PDF/);
    await expect(processUpload("data.json", strToU8("{bad"))).rejects.toThrow(/isn't valid/);
    await expect(processUpload("old.doc", strToU8("x"))).rejects.toThrow(/Legacy Office/);
    await expect(processUpload("run.exe", strToU8("x"))).rejects.toThrow(/Executable/);
    const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3]);
    expect((await processUpload("ok.png", png)).kind).toBe("image");
    const csv = await processUpload("d.csv", strToU8("a,b\n1,2\n"));
    expect(csv.meta).toMatchObject({ rows: 2, columns: 2 });
  });
  it("extracts supported files from a zip and skips dangerous paths", async () => {
    const zip = zipSync({ "src/app.ts": strToU8("export const a = 1;"), "node_modules/x/index.js": strToU8("x"), "img.png": new Uint8Array([1]) });
    const r = await processUpload("code.zip", zip);
    expect(r.meta.files).toEqual(["src/app.ts"]);
    expect(r.text).toContain("### FILE: src/app.ts");
  });
  it("formats files as untrusted, query-compressed context with images separated", () => {
    const base = { userId: "u", conversationId: null, messageId: null, mime: "text/plain", size: 1, status: "ready", error: null, createdAt: new Date() };
    const out = formatFiles([
      { ...base, id: "1", name: "notes.txt", kind: "document", text: "Riverpod notes", imageData: null, meta: {} },
      { ...base, id: "2", name: "pic.png", kind: "image", mime: "image/png", text: null, imageData: "AAAA", meta: {} },
    ], "riverpod", new Set(["1", "2"]));
    expect(out.text).toContain('<file name="notes.txt" type="document">');
    expect(out.images).toEqual([{ mime: "image/png", data: "AAAA" }]);
  });
});

describe("chat lock", () => {
  it("issues tokens bound to the user that expire", async () => {
    const { token } = await issueUnlockToken("secret", "user-1");
    expect(await verifyUnlockToken("secret", "user-1", token)).toBe(true);
    expect(await verifyUnlockToken("secret", "user-2", token)).toBe(false);
    expect(await verifyUnlockToken("other", "user-1", token)).toBe(false);
    const expired = await issueUnlockToken("secret", "user-1", -1000);
    expect(await verifyUnlockToken("secret", "user-1", expired.token)).toBe(false);
  });
  it("hashes PINs with a salt", async () => {
    const a = await hashPin("1234");
    expect((await hashPin("1234", a.salt)).hash).toBe(a.hash);
    expect((await hashPin("1235", a.salt)).hash).not.toBe(a.hash);
  });
});

describe("self-retraining decision", () => {
  it("applies only clear, non-regressing improvements", () => {
    expect(shouldApply(6.5, 7.4, [{ before: 6, after: 7 }, { before: 7, after: 8 }])).toBe(true);
    expect(shouldApply(6.5, 6.8, [])).toBe(false);
    expect(shouldApply(4, 5.5, [])).toBe(false);
    expect(shouldApply(6, 7.5, [{ before: 9, after: 5 }, { before: 5, after: 9 }])).toBe(false);
  });
});

describe("tools still route", () => {
  it("regenerate is detected", () => {
    expect(ruleDecision("try again", { hasHistory: true, searchMode: "auto" })).toMatchObject({ tool: "regenerate" });
  });
});
