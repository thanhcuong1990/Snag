[← Snag](../README.md)

# How devices connect

Snag uses a secure connection flow to ensure your network traffic remains private. It balances high security with a "zero-config" developer experience:

## Smart Security (TLS)

Traffic is protected by **TLS** (Transport Layer Security). After TLS is established, clients send packets in clear JSON over the encrypted transport channel.

- **No PIN pairing flow**: Clients no longer require interactive PIN verification.
- **Security boundary**: Data remains protected in transit by TLS, which prevents other apps on the network from reading captured payloads.
- **Zero-config flow**: Clients connect, exchange `hello`/`auth_success`, and start streaming data.

```mermaid
sequenceDiagram
    participant Client as iOS/Android Client
    participant Server as Mac App (Snag)

    Client->>Server: Connect (TLS)
    Client->>Server: Hello (Device ID)
    Server-->>Client: Auth Success (Mode: Cleartext)
    loop Secure Data Stream
        Client->>Server: Send Data (Cleartext over TLS)
    end
```

When a new device connects over your local network, it appears in the sidebar and starts streaming after TLS + handshake (`hello`/`auth_success`).

## 🛡️ Security Verification

You can verify that traffic is encrypted using **Wireshark**:

1.  Capture traffic on your local network interface.
2.  Filter by port: `tcp.port == 43435`.
3.  You will see the **TLS handshake**, then only encrypted application data.
