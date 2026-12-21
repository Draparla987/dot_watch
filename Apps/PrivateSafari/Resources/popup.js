"use strict";

// Invoked only by the explicit Connect button. Isolated-world script, top frame
// only, exact HTTPS origin, normal same-origin fetch, no integrity bypass.
async function readOwnSession() {
  if (location.origin !== "https://chatgpt.com") return {error: "wrong_site"};
  try {
    const response = await fetch("https://chatgpt.com/api/auth/session", {
      credentials: "same-origin", cache: "no-store", redirect: "error",
      headers: {Accept: "application/json"}, signal: AbortSignal.timeout(15000)
    });
    if (!response.ok || response.url !== "https://chatgpt.com/api/auth/session") return {error: "sign_in_first"};
    const session = await response.json();
    const token = session.accessToken;
    if (session.error || session.workspaceTokenExchangeError || typeof token !== "string" || token.length < 1 || token.length > 60000 || /\s/.test(token)) return {error: "sign_in_first"};
    const parts = token.split(".");
    if (parts.length !== 3) return {error: "unsupported_session"};
    const segment = parts[1].replaceAll("-", "+").replaceAll("_", "/");
    const claims = JSON.parse(atob(segment + "=".repeat((4 - segment.length % 4) % 4)));
    const auth = claims["https://api.openai.com/auth"];
    const account = auth?.chatgpt_account_id ?? auth?.account_id;
    if (typeof account !== "string" || account.length < 1 || account.length > 128 || /[\r\n]/.test(account)) return {error: "unsupported_session"};
    if (typeof claims.exp !== "number" || !Number.isFinite(claims.exp) || claims.exp * 1000 <= Date.now()) return {error: "sign_in_first"};
    // Claims only select the account header. The native extension verifies this
    // bearer with the real Dot service before staging anything.
    return {credentials: {access_token: token, account_id: account}};
  } catch { return {error: "sign_in_first"}; }
}

const connect = document.getElementById("connect");
const status = document.getElementById("status");
const returnLink = document.getElementById("return");
// Use Safari's UI language. A Traditional Chinese locale keeps the original copy.
const language = browser.i18n?.getUILanguage?.() || globalThis.navigator?.language || "";
const simplifiedChinese = /^zh-(?:Hans(?:-|$)|CN$|SG$)/i.test(language.replaceAll("_", "-"));
if (simplifiedChinese) {
  document.documentElement.lang = "zh-Hans";
  document.title = "Dot 账号连接";
  document.getElementById("heading").textContent = "连接你的 Dot";
  document.getElementById("instructions").textContent = "请先在 chatgpt.com 登录，只连接你自己的账号。";
  document.getElementById("disclosure").textContent = "轻点下方按钮后，扩展会读取当前会话的访问令牌和账号 ID，交给第三方应用 Dot。应用可在登录过期或退出前访问你的账号。扩展不会读取密码。";
  connect.textContent = "将此账号连接到 Dot";
  returnLink.textContent = "返回 Dot";
}
const messages = simplifiedChinese ? {
  wrong_site: "请在此 Safari 标签页中打开 chatgpt.com，登录自己的账号后重试。",
  sign_in_first: "请在此 Safari 标签页中登录 ChatGPT 后重试。",
  unsupported_session: "暂不支持此浏览器的登录会话格式。",
  sign_out_first: "请先在 Dot 中退出登录，再连接其他账号。",
  access_unavailable: "Dot 连接失败，扩展未保存登录信息。",
  invalid_session: "登录信息传输失败，请重试。",
  checkingAccount: "正在核对登录账号…",
  checkingAccess: "正在确认 Dot 的访问权限…",
  ready: "已验证。返回 Dot 后，应用会将登录信息存入钥匙串并显示你的头像。",
  failed: "未能完成设置，请重试。"
} : {
  wrong_site: "Open chatgpt.com in this Safari tab, sign in as yourself, then try again.",
  sign_in_first: "Sign in to ChatGPT in this Safari tab, then try again.",
  unsupported_session: "This browser session format is not supported by the private setup yet.",
  sign_out_first: "Sign out in the Dot app before connecting a different account.",
  access_unavailable: "Dot no pudo completar la vinculación. La extensión no guardó el inicio de sesión.",
  invalid_session: "The sign-in could not be transferred. Please try again.",
  checkingAccount: "Checking your signed-in account…",
  checkingAccess: "Checking access to your Dot…",
  ready: "Ready. Return to Dot to save this sign-in in Keychain and see your character.",
  failed: "Private setup could not finish. Please try again."
};

connect.addEventListener("click", async () => {
  connect.disabled = true;
  status.textContent = messages.checkingAccount;
  try {
    const [tab] = await browser.tabs.query({active: true, currentWindow: true});
    if (!tab || new URL(tab.url).origin !== "https://chatgpt.com") throw {code: "wrong_site"};
    const results = await browser.scripting.executeScript({target: {tabId: tab.id, frameIds: [0]}, func: readOwnSession, world: "ISOLATED"});
    const result = results?.[0]?.result;
    if (!result?.credentials) throw {code: result?.error ?? "invalid_session"};
    status.textContent = messages.checkingAccess;
    const response = await browser.runtime.sendNativeMessage("dev.dotwatch.app", {operation: "connect", credentials: result.credentials});
    // Never put the token in a URL, DOM, console, storage API or error message.
    if (response?.ok !== true) throw {code: response?.code ?? "invalid_session", detalle: response?.detalle};
    status.textContent = messages.ready;
    returnLink.hidden = false;
  } catch (error) {
    const mensaje = messages[error?.code] ?? messages.failed;
    status.textContent = typeof error?.detalle === "string" && error.code === "access_unavailable"
      ? `${mensaje} ${error.detalle}`
      : mensaje;
    connect.disabled = false;
  }
});
