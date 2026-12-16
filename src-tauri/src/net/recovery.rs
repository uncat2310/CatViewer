use super::{Client, Duration};
use std::error::Error;
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};

#[derive(Default)]
pub(super) struct NetworkChanges {
    pending: Arc<AtomicBool>,
    #[cfg(windows)]
    token: Option<i64>,
}

impl NetworkChanges {
    pub(super) fn listen() -> Self {
        #[cfg(windows)]
        {
            use windows::Networking::Connectivity::{
                NetworkInformation, NetworkStatusChangedEventHandler,
            };
            let pending = Arc::new(AtomicBool::new(false));
            let flag = pending.clone();
            let token = NetworkInformation::NetworkStatusChanged(
                &NetworkStatusChangedEventHandler::new(move |_| {
                    flag.store(true, Ordering::Release);
                    Ok(())
                }),
            )
            .ok();
            Self { pending, token }
        }
        #[cfg(not(windows))]
        Self::default()
    }

    pub(super) fn take(&self) -> bool {
        self.pending.swap(false, Ordering::AcqRel)
    }
}

#[cfg(windows)]
impl Drop for NetworkChanges {
    fn drop(&mut self) {
        if let Some(token) = self.token {
            let _ =
                windows::Networking::Connectivity::NetworkInformation::RemoveNetworkStatusChanged(
                    token,
                );
        }
    }
}

#[derive(Debug, PartialEq)]
pub(super) enum Failure {
    Dns,
    Timeout,
    Connect,
    Lost,
    Tls,
    Other,
}

impl Failure {
    pub(super) fn from_error(error: &reqwest::Error) -> Self {
        if error.is_timeout() {
            return Self::Timeout;
        }
        let mut cause = error.source();
        while let Some(detail) = cause {
            if let Some(io) = detail.downcast_ref::<std::io::Error>() {
                use std::io::ErrorKind::*;
                if matches!(io.raw_os_error(), Some(11001..=11004)) {
                    return Self::Dns;
                }
                match io.kind() {
                    ConnectionReset | ConnectionAborted | BrokenPipe | UnexpectedEof => {
                        return Self::Lost;
                    }
                    InvalidData if error.is_connect() => return Self::Tls,
                    _ => {}
                }
            }
            cause = detail.source();
        }
        if error.is_connect() {
            Self::Connect
        } else {
            Self::Other
        }
    }

    pub(super) fn message(&self, proxy: bool) -> &'static str {
        match self {
            Self::Dns if proxy => "无法解析代理地址，请检查代理设置。",
            Self::Dns => "域名解析失败，请检查 DNS 或代理设置。",
            Self::Timeout => "请求超时，请检查代理分流或更换节点。",
            Self::Connect if proxy => "代理连接失败，请检查地址和端口。",
            Self::Connect => "无法建立连接，请检查网络或代理。",
            Self::Lost => "网络连接中断，请检查网络或 VPN 后重试。",
            Self::Tls => "安全连接失败，请检查系统时间和代理证书。",
            Self::Other => "网络请求失败，请检查连接和代理。",
        }
    }

    pub(super) fn retry(&self, request: &reqwest::Request) -> bool {
        matches!(self, Self::Dns | Self::Timeout | Self::Connect | Self::Lost)
            && request.method() == reqwest::Method::GET
            && super::site_url(request.url())
    }
}

pub(super) fn fresh_client(proxy: &str) -> Result<Client, String> {
    let builder = super::client_builder(proxy)?.timeout(Duration::from_secs(12));
    #[cfg(windows)]
    let builder = if proxy.is_empty() {
        builder.dns_resolver(Arc::new(FreshDns))
    } else {
        builder
    };
    builder
        .build()
        .map_err(|_| "无法重建网络连接。".to_string())
}

#[cfg(windows)]
struct FreshDns;

#[cfg(windows)]
impl reqwest::dns::Resolve for FreshDns {
    fn resolve(&self, name: reqwest::dns::Name) -> reqwest::dns::Resolving {
        Box::pin(async move {
            let host = name.as_str();
            // Do not pre-resolve a destination when a proxy owns the lookup.
            if matches!(host, crate::gallery::PUBLIC | crate::gallery::PRIVATE) {
                let hostname = host.to_owned();
                let task = tokio::task::spawn_blocking(move || query_uncached(&hostname));
                if let Ok(Ok(addresses)) = tokio::time::timeout(Duration::from_secs(2), task).await
                    && !addresses.is_empty()
                {
                    return Ok(Box::new(addresses.into_iter()) as reqwest::dns::Addrs);
                }
            }
            let addresses = tokio::net::lookup_host((host, 0))
                .await?
                .collect::<Vec<_>>();
            Ok(Box::new(addresses.into_iter()) as reqwest::dns::Addrs)
        })
    }
}

#[cfg(windows)]
fn query_uncached(host: &str) -> Vec<std::net::SocketAddr> {
    use std::{
        net::{IpAddr, SocketAddr},
        ptr::null_mut,
    };
    use windows_sys::Win32::NetworkManagement::Dns::*;
    let mut addresses = Vec::new();
    let wide: Vec<u16> = host.encode_utf16().chain([0]).collect();
    for kind in [DNS_TYPE_A, DNS_TYPE_AAAA] {
        let mut list = null_mut();
        let options = DNS_QUERY_BYPASS_CACHE | DNS_QUERY_NO_MULTICAST | DNS_QUERY_TREAT_AS_FQDN;
        // SAFETY: wide is NUL terminated. Windows owns this list until DnsFree;
        // only copy address bytes from the matching union variant, never retain pointers.
        unsafe {
            let status = DnsQuery_W(
                wide.as_ptr(),
                kind,
                options,
                null_mut(),
                &mut list,
                null_mut(),
            );
            let mut current = list;
            while status == 0 && !current.is_null() {
                let row = &*current;
                current = row.pNext;
                if row.wType != kind {
                    continue;
                }
                let ip = match kind {
                    DNS_TYPE_A if row.wDataLength == 4 => {
                        IpAddr::from(row.Data.A.IpAddress.to_ne_bytes())
                    }
                    DNS_TYPE_AAAA if row.wDataLength == 16 => {
                        IpAddr::from(row.Data.AAAA.Ip6Address.IP6Byte)
                    }
                    _ => continue,
                };
                let addr = SocketAddr::new(ip, 0);
                if !addresses.contains(&addr) {
                    addresses.push(addr);
                }
            }
            if !list.is_null() {
                DnsFree(list.cast(), DnsFreeRecordList);
            }
        }
    }
    addresses
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{config::ConfigStore, net::Network};
    use tokio::io::AsyncReadExt;

    #[test]
    fn retry_only_site_reads_and_transient_failures() {
        let client = Client::new();
        let read = client.get("https://e-hentai.org/").build().unwrap();
        let form = client.post("https://e-hentai.org/").build().unwrap();
        let other = client.get("https://example.org/").build().unwrap();
        for failure in [
            Failure::Dns,
            Failure::Connect,
            Failure::Timeout,
            Failure::Lost,
        ] {
            assert!(failure.retry(&read));
            assert!(!failure.retry(&form));
            assert!(!failure.retry(&other));
        }
        assert!(!Failure::Tls.retry(&read));
        assert!(!Failure::Other.retry(&read));
    }

    #[tokio::test]
    async fn changed_network_renews_pool_and_retry_stays_on_local_proxy() {
        let tmp = tempfile::tempdir().unwrap();
        let config = Arc::new(ConfigStore::open(tmp.path()).unwrap());
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = format!("http://{}", listener.local_addr().unwrap());
        let net = Network::new(config).unwrap();
        net.swap_client(net.prepare_client(&address).unwrap())
            .unwrap();
        let old = net.route();
        net.changes.pending.store(true, Ordering::Release);
        let current = net.route();
        assert!(!Arc::ptr_eq(&old, &current));
        assert_eq!(current.proxy, address);
        let proxy = tokio::spawn(async move {
            let mut count = 0;
            while let Ok(Ok((mut stream, _))) =
                tokio::time::timeout(Duration::from_secs(2), listener.accept()).await
            {
                let mut buf = [0; 512];
                let n = stream.read(&mut buf).await.unwrap();
                assert!(buf[..n].starts_with(b"CONNECT e-hentai.org:443 "));
                count += 1;
                if count > 2 {
                    break;
                }
            }
            count
        });
        let url = url::Url::parse("https://e-hentai.org/").unwrap();
        assert!(net.html(url).await.is_err());
        assert_eq!(proxy.await.unwrap(), 2);
    }
}
