// What many real extensions do: the popup asks the worker which tab is shown.
chrome.runtime.onMessage.addListener((message, sender, respond) => {
  chrome.tabs.query({ active: true, currentWindow: true }, ([tab]) => respond(tab ? tab.title : "none"));
  return true;
});
