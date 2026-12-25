#include "warrantyform.h"
#include <QApplication>
#include <QTimer>
#include <QWebEnginePage>
#include <QWebEngineProfile>
#include <QWebEngineScript>
#include <QWebEngineUrlRequestInterceptor>

// A static fixture uses the production origin check without accessing Dell.
class Offline final : public QWebEngineUrlRequestInterceptor {
public:
  void interceptRequest(QWebEngineUrlRequestInfo &info) override {
    if (info.requestUrl().scheme() != "data")
      info.block(true);
  }
};

int main(int argc, char **argv) {
  QApplication app(argc, argv);
  Offline offline;
  QWebEngineProfile profile;
  profile.setUrlRequestInterceptor(&offline);
  QWebEnginePage page(&profile);
  const auto state = WarrantyForm::guarded(WarrantyForm::searchState("ABC1234"));
  if (state.isEmpty() || !WarrantyForm::searchState("bad input").isEmpty())
    return 1;
  if (!WarrantyForm::allowedFrame(QUrl("about:blank")) ||
      !WarrantyForm::allowedFrame(QUrl("about:srcdoc")) ||
      !WarrantyForm::allowedFrame(QUrl("blob:https://www.dell.com/example")) ||
      WarrantyForm::allowedFrame(QUrl("file:///tmp/local")) ||
      WarrantyForm::allowedFrame(QUrl("javascript:void(0)")) ||
      WarrantyForm::allowedFrame(QUrl("http://www.dell.com/")))
    return 10;
  QObject::connect(&page, &QWebEnginePage::loadFinished, &page, [&](bool ok) {
    if (!ok) {
      app.exit(2);
      return;
    }
    const auto script = QStringLiteral(R"JS((()=>{
      const inspect = () => %1;
      const field = document.querySelector("#homemfe-dropdown-input");
      const button = document.querySelector("#btnSubmit");
      let clicks = 0, input = "";
      field.addEventListener("input", () => input = field.value);
      button.addEventListener("click", () => ++clicks);
      history.replaceState(null, "", "/support/contractservices/en-us/");
      if (inspect() !== "" || field.value || clicks) return 3;
      history.replaceState(null, "", "/support/home/en-ca");
      button.hidden = true;
      if (inspect() !== "missing" || field.value) return 4;
      button.hidden = false;
      const notice = document.createElement("div");
      notice.textContent = "Please confirm you’re a human and, if necessary, resubmit your request.";
      document.body.append(notice);
      if (inspect() !== "verification" || input || clicks) return 11;
      notice.hidden = true;
      if (inspect() !== "ready" || input !== "ABC1234" || clicks) return 5;
      field.value = "";
      if (inspect() !== "ready" || field.value || clicks) return 6;
      field.value = "existing";
      if (inspect() !== "ready" || field.value !== "existing" || clicks) return 7;
      button.querySelector("span").click();
      if (inspect() !== "1" || clicks !== 1) return 12;
      const frame = document.createElement("iframe");
      frame.title = "Human verification";
      document.body.append(frame);
      if (inspect() !== "verification" || clicks !== 1) return 13;
      frame.remove();
      if (inspect() !== "1" || clicks !== 1) return 14;
      const root = document.querySelector("#mfe-searchproduct");
      root.replaceWith(root.cloneNode(true));
      const next = document.querySelector("#homemfe-dropdown-input");
      next.dispatchEvent(new KeyboardEvent("keydown", {key:"Enter", bubbles:true}));
      if (inspect() !== "2" || clicks !== 1) return 15;
      return document.querySelector("#mh-search-input").value ? 16 : 0;
    })())JS").arg(state);
    page.runJavaScript(script, QWebEngineScript::ApplicationWorld,
                       [&](const QVariant &result) {
      bool valid = false;
      int code = result.toInt(&valid);
      app.exit(valid ? code : 8);
    });
  });
  page.setHtml(R"HTML(<input id="mh-search-input">
    <div id="mfe-searchproduct">
      <input id="homemfe-dropdown-input" type="search" placeholder="Service tag">
      <button id="btnSubmit"><span>Search</span></button>
    </div>)HTML", WarrantyForm::home);
  QTimer::singleShot(10000, &app, [&] { app.exit(9); });
  return app.exec();
}
