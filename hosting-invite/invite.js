"use strict";

const strings = {
  ja: {
    language: "言語",
    title: "日記への招待",
    description: "アプリで日記を確認して、自分の名前を決めてから「日記に参加」を押してください。",
    invalidTitle: "招待を開けません",
    invalidDescription: "友だちから届いたリンクを最後までコピーして開くか、新しい招待をお願いしてください。",
    open: "DiaryRollで開く",
    download: "TestFlightでインストール",
    reopen: "インストールしたら、同じ招待リンクをもう一度開いてください。",
    notice: "4秒後にTestFlightに移動します。",
    cancel: "移動を止める",
    limit: "招待は発行から24時間有効です。日記には作成者を含めて最大8人が参加できます。招待リンクは大切に扱ってください。",
    instructions: "開かない場合は、アプリのホームで人と＋のアイコンを押し、「招待を受ける」にコードを貼り付けてください。",
    copy: "招待コードをコピー",
    copied: "コードをコピーしました。",
    manual: "下のコードを長押しして全文をコピーしてください。",
    install: "初めての方は、iPhoneにTestFlightを入れ、別途届いたテスト用リンクからDiaryRollをインストールして、この招待をもう一度開いてください。",
  },
  ko: {
    language: "언어",
    title: "일기 초대장",
    description: "앱에서 일기를 확인하고 내 이름을 정한 뒤 ‘일기에 참여하기’를 눌러 주세요.",
    invalidTitle: "초대장을 열 수 없어요",
    invalidDescription: "친구가 보낸 링크를 끝까지 복사해 다시 열거나 새 초대장을 요청해 주세요.",
    open: "DiaryRoll에서 열기",
    download: "TestFlight로 설치하기",
    reopen: "설치가 끝나면 이 초대 링크를 다시 열어 주세요.",
    notice: "4초 후 TestFlight로 이동해요.",
    cancel: "이동 취소",
    limit: "초대 링크는 24시간 동안 유효해요. 만든 사람을 포함해 최대 8명이 참여할 수 있어요. 링크는 함께할 친구에게만 보내 주세요.",
    instructions: "앱이 열리지 않으면 홈에서 사람과 ＋가 그려진 아이콘을 누르고 ‘초대받았어요’에 코드를 붙여 넣어 주세요.",
    copy: "초대 코드 복사",
    copied: "초대 코드를 복사했어요.",
    manual: "아래 코드를 길게 눌러 전체를 복사해 주세요.",
    install: "처음이라면 iPhone에 TestFlight를 설치하고 별도로 받은 테스트 링크로 DiaryRoll을 설치한 뒤 이 초대장을 다시 열어 주세요.",
  },
  en: {
    language: "Language",
    title: "You’re invited to a diary",
    description: "Open the diary in the app, choose your display name, then tap “Join diary”.",
    invalidTitle: "Can’t open this invitation",
    invalidDescription: "Try copying the entire link from your friend, or ask them for a new invitation.",
    open: "Open in DiaryRoll",
    download: "Install with TestFlight",
    reopen: "After you install DiaryRoll, open this invitation link again.",
    notice: "Opening TestFlight in 4 seconds.",
    cancel: "Stay here",
    limit: "This link is valid for 24 hours. Up to 8 people can join, including the creator. Only share it with friends you want to invite.",
    instructions: "If the app doesn’t open, tap the people icon with a plus on the DiaryRoll home screen. Choose “Join” and paste the code.",
    copy: "Copy invite code",
    copied: "Invite code copied.",
    manual: "Touch and hold the code below to copy it in full.",
    install: "New to DiaryRoll? Install TestFlight on your iPhone, use the separate beta link to install DiaryRoll, then reopen this invitation.",
  },
};

const byId = id => document.getElementById(id);
let language = (navigator.languages || [navigator.language])
  .map(tag => tag.toLowerCase().split("-")[0])
  .find(code => Object.hasOwn(strings, code)) || "ja";

// Keep the invitation in the fragment. Only the app checks expiry and membership.
function invitation() {
  const { pathname, search, hash } = window.location;
  if (pathname !== "/join" || search) return null;
  return /^#(?<token>[A-Za-z0-9_-]{43})(?:\.(?<group>[A-Za-z0-9]{8}))?$/.exec(hash)?.groups;
}

// Never direct an invitee to another app's beta, even if the link was edited.
async function approvedGroup(group) {
  try {
    const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(group));
    const hex = Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, "0")).join("");
    return hex === "1a263e0fd77654d1a0a5cad154206e4936b1fbaa8be0e52050eb4f4269b3f0ab";
  } catch {
    return false;
  }
}

let automatic = true;
let timer;
function stopForward() {
  automatic = false;
  window.clearTimeout(timer);
  byId("forward").hidden = true;
}

function scheduleForward(url, hash) {
  // Match only normal iPhone Safari, excluding webviews and other browsers.
  const safari = /^Mozilla\/5\.0 \(iPhone; CPU iPhone OS [\d_]+ like Mac OS X\) AppleWebKit\/[\d.]+ \(KHTML, like Gecko\) Version\/[\d.]+ Mobile\/[A-Za-z0-9]+ Safari\/[\d.]+$/;
  if (!automatic || document.hidden || window.self !== window.top || !safari.test(navigator.userAgent)) return;
  try {
    // One offer per tab. Never save an invitation or an identifier.
    const key = "aimasho.offeredTestFlight";
    if (window.sessionStorage.getItem(key)) return;
    window.sessionStorage.setItem(key, "1");
  } catch {
    return;
  }
  byId("forward").hidden = false;
  timer = window.setTimeout(() => {
    stopForward();
    if (!document.hidden && window.location.hash === hash) window.location.assign(url);
  }, 4000);
}

async function render() {
  const labels = strings[language];
  const invite = invitation();
  const hash = window.location.hash;
  document.documentElement.lang = language;
  byId("language").value = language;
  byId("language").ariaLabel = labels.language;
  byId("language").hidden = false;
  for (const id of ["open", "download", "reopen", "notice", "cancel", "limit", "instructions", "copy", "install"]) {
    byId(id).textContent = labels[id];
  }
  byId("title").textContent = invite ? labels.title : labels.invalidTitle;
  document.title = "DiaryRoll · " + byId("title").textContent;
  byId("description").textContent = invite ? labels.description : labels.invalidDescription;
  byId("code").hidden = true;
  byId("code").value = "";
  byId("status").textContent = "";
  byId("actions").hidden = !invite;
  byId("install").hidden = !invite;
  byId("forward").hidden = true;
  byId("beta").hidden = true;
  byId("download").removeAttribute("href");
  if (!invite?.group || !await approvedGroup(invite.group) || hash !== window.location.hash) return;
  const url = "https://testflight.apple.com/join/" + invite.group;
  byId("download").href = url;
  byId("beta").hidden = false;
  byId("install").hidden = true;
  scheduleForward(url, hash);
}

byId("cancel").addEventListener("click", stopForward);
byId("download").addEventListener("click", stopForward);
byId("language").addEventListener("focus", stopForward);
byId("language").addEventListener("change", () => {
  stopForward();
  const selected = byId("language").value;
  if (Object.hasOwn(strings, selected)) language = selected;
  return render();
});
byId("open").addEventListener("click", () => {
  stopForward();
  const token = invitation()?.token;
  if (token) window.location.assign("aimasho://join?token=" + token);
});
byId("copy").addEventListener("click", async () => {
  stopForward();
  const token = invitation()?.token;
  if (!token) return;
  const code = byId("code");
  code.hidden = true;
  code.value = "";
  try {
    await navigator.clipboard.writeText(token);
    if (token === invitation()?.token) byId("status").textContent = strings[language].copied;
  } catch {
    if (token !== invitation()?.token) return;
    byId("status").textContent = strings[language].manual;
    code.hidden = false;
    code.value = token;
    code.select();
  }
});
window.addEventListener("hashchange", () => {
  stopForward();
  return render();
});
window.addEventListener("pagehide", stopForward);
document.addEventListener("visibilitychange", () => {
  if (document.hidden) stopForward();
});
render();
