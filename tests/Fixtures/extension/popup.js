(async () => {
  const tabs = await chrome.tabs.query({ active: true, currentWindow: true });
  const worker = await chrome.runtime.sendMessage("active?");
  const [{ result }] = await chrome.scripting.executeScript({
    target: { tabId: tabs[0].id }, func: () => `${document.title}/${document.documentElement.dataset.smokeExtension}` });
  const all = await chrome.tabs.query({});
  const back = await new Promise((done) => chrome.tabs.query({ active: true, url: "*://nowhere.test/*" }, done));
  const { id } = await chrome.windows.getCurrent();
  document.title = `${tabs.length} ${tabs[0].title} | ${worker} | ${result} | ${all.length} ${back.length} ${tabs[0].windowId === id}`;
  setTimeout(() => chrome.runtime.openOptionsPage(), 2000);
})().catch((error) => { document.title = "FAILED " + error.message; });
