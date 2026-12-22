// Loaded in the parent by BrowserGlue.sys.mjs. Keep names and session IDs
// inside the browser. Only opaque, per-context tokens go to local Tor.
{
  const pps = Cc["@mozilla.org/network/protocol-proxy-service;1"]
    .getService(Ci.nsIProtocolProxyService);
  const groups = new Map();
  const token = () => Services.uuid.generateUUID().toString().slice(1, -1);
  function isolationKey(channel) {
    const attrs = channel.loadInfo.originAttributes;
    const domain = attrs.firstPartyDomain;
    // A channel without a site must never join an unrelated site's group.
    if (!domain) {
      return token();
    }
    const key = JSON.stringify([domain, attrs.userContextId, attrs.privateBrowsingId]);
    if (!groups.has(key)) {
      if (groups.size >= 4096) {
        groups.delete(groups.keys().next().value);
      }
      groups.set(key, token());
    }
    return groups.get(key);
  }

  pps.registerChannelFilter({
    QueryInterface: ChromeUtils.generateQI(["nsIProtocolProxyChannelFilter"]),
    applyFilter(channel, proxy, callback) {
      if (proxy?.type !== "socks" || proxy.host !== "127.0.0.1" || proxy.port !== 9150) {
        callback.onProxyFilterResult(proxy);
        return;
      }
      let id;
      try {
        id = isolationKey(channel);
      } catch {
        id = token();
      }
      // Isolate both Tor streams and Gecko's pooled proxy connections.
      callback.onProxyFilterResult(pps.newProxyInfoWithAuth(
        "socks", proxy.host, proxy.port, id, "archvm", "", id,
        proxy.flags | Ci.nsIProxyInfo.TRANSPARENT_PROXY_RESOLVES_HOST,
        proxy.failoverTimeout, null
      ));
    },
  }, 0);
}
