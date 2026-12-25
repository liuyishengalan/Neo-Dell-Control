#pragma once

#include "supportdata.h"

namespace WarrantyForm {
inline const QUrl home("https://www.dell.com/support/home/en-us");

// Leave human verification entirely to the user. Do not read frame contents,
// submit a form, or accept a result behind a visible verification prompt.
inline QString guarded(const QString &script) {
  return QStringLiteral(R"JS((() => {
    const prompt = /confirm you(?:[\u2019']re| are) a human|i[\u2019']m not a robot|verify (?:that )?you are human|human verification|\u4eba\u673a\u9a8c\u8bc1|\u4eba\u6a5f\u9a57\u8b49|\u6211\u4e0d\u662f\u673a\u5668\u4eba|\u6211\u4e0d\u662f\u6a5f\u5668\u4eba/i;
    if (prompt.test(document.body?.innerText || "") ||
        [...document.querySelectorAll("iframe, [role=dialog]")].some(el => {
          const label = [el.title, el.getAttribute("aria-label")].join(" ");
          return (prompt.test(label) || /captcha/i.test(label)) &&
                 el.getBoundingClientRect().width > 0 && el.getBoundingClientRect().height > 0 &&
                 getComputedStyle(el).visibility === "visible";
        }))
      return "verification";
    return %1;
  })())JS").arg(script);
}

inline bool allowedFrame(const QUrl &url) {
  return url.scheme() == "https" || url == QUrl("about:blank") ||
         url == QUrl("about:srcdoc") ||
         (url.scheme() == "blob" && QUrl(url.path()).scheme() == "https");
}

// Observe the dedicated search in the isolated application world. Keep the
// listener on the document because Dell can replace the form after a search.
// The page owns submission, including any follow-up human verification.
inline QString searchState(const QString &tag) {
  if (!Support::validTag(tag))
    return {};
  return QStringLiteral(R"JS((() => {
    if (location.origin !== "https://www.dell.com" ||
        !/^\/support\/home\/en-[a-z]{2}\/?$/.test(location.pathname))
      return "";
    const fieldSelector = "#mfe-searchproduct #homemfe-dropdown-input";
    const buttonSelector = "#mfe-searchproduct button#btnSubmit";
    if (!document.dellControlSearch) {
      const state = document.dellControlSearch = {attempts: 0, prepared: false};
      const start = () => {
        ++state.attempts;
        state.started = performance.now();
        state.failure = 0;
      };
      // Main-frame loadingChanged does not cover asynchronous searches.
      // Expose only an HTTP status for a same-origin support request.
      if (typeof PerformanceObserver !== "undefined") {
        new PerformanceObserver(list => {
          if (!state.attempts || state.failure) return;
          for (const entry of list.getEntries()) {
            if (entry.startTime >= state.started && entry.responseStatus >= 400 &&
                ["fetch", "xmlhttprequest"].includes(entry.initiatorType) &&
                entry.name.startsWith(location.origin + "/support/")) {
              state.failure = entry.responseStatus;
              break;
            }
          }
        }).observe({entryTypes: ["resource"]});
      }
      document.addEventListener("click", event => {
        if (event.target.closest?.(buttonSelector)) start();
      }, true);
      document.addEventListener("keydown", event => {
        if (event.key === "Enter" && event.target.matches?.(fieldSelector))
          start();
      }, true);
    }
    const state = document.dellControlSearch;
    if (state.attempts) return String(state.attempts);
    const field = document.querySelector(fieldSelector);
    const button = document.querySelector(buttonSelector);
    if (!field || !button || field.disabled || field.readOnly ||
        !field.getClientRects().length || !button.getClientRects().length ||
        field.type !== "search" || !/service tag/i.test(field.placeholder))
      return "missing";
    if (!state.prepared) {
      state.prepared = true;
      if (!field.value && document.activeElement !== field) {
        field.value = "%1";
        field.dispatchEvent(new Event("input", {bubbles: true}));
        field.dispatchEvent(new Event("change", {bubbles: true}));
        field.scrollIntoView({block: "center"});
      }
    }
    return "ready";
  })())JS").arg(tag);
}
} // namespace WarrantyForm
