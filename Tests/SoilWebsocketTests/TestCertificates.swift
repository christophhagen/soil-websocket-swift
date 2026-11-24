import NIOSSL

/**
 Certificates for testing secure websockets.

 A test certificate authority, and a server certificate signed by it for `localhost` and `127.0.0.1`.
 Generated with `openssl`, valid until 2076.
 - Warning: Only use for testing, the private key is public.
 */
enum TestCertificates {

    /// The certificate of the test certificate authority
    static let authorityPEM = """
-----BEGIN CERTIFICATE-----
MIIBqDCCAU2gAwIBAgIUARxi8x/gU/w63asUOggMS+6EsX4wCgYIKoZIzj0EAwIw
IDEeMBwGA1UEAwwVU29pbFdlYnNvY2tldCBUZXN0IENBMCAXDTI2MTEyNDExMzcx
N1oYDzIwNzYxMTExMTEzNzE3WjAgMR4wHAYDVQQDDBVTb2lsV2Vic29ja2V0IFRl
c3QgQ0EwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAASh9IZHZCCN3dk3LXlRXXwf
XjPHciy09A62juev16891IvtlrmetvSgp+MxRMu0uovpV95VlWEVip3yhjHtq6Xw
o2MwYTAdBgNVHQ4EFgQUDwYVk0VeemY884c5Bo5RAoEgPIowHwYDVR0jBBgwFoAU
DwYVk0VeemY884c5Bo5RAoEgPIowDwYDVR0TAQH/BAUwAwEB/zAOBgNVHQ8BAf8E
BAMCAQYwCgYIKoZIzj0EAwIDSQAwRgIhAMIuSNrHCEL+PS0ATt+vt44bE6/CR5IQ
aCQgOx9ygYRrAiEApX+gCoVoA9I6w1YSjxItKWeJ/P5ELAUNnOFPwSrh4x4=
-----END CERTIFICATE-----
"""

    /// The server certificate for `localhost` and `127.0.0.1`
    static let serverPEM = """
-----BEGIN CERTIFICATE-----
MIIByDCCAW6gAwIBAgIUBLRL0gaeQGZXGfnm80sJscfEtrEwCgYIKoZIzj0EAwIw
IDEeMBwGA1UEAwwVU29pbFdlYnNvY2tldCBUZXN0IENBMCAXDTI2MTEyNDExMzcx
N1oYDzIwNzYxMTExMTEzNzE3WjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwWTATBgcq
hkjOPQIBBggqhkjOPQMBBwNCAAR9As2BuLqmJ6lL5VMAGweWcIymFoKmema1TeKE
ghOmyZiKEoVGbUiXFZLsoDyd1vkpSI9/5V/wG3wJ1yFkwwlco4GPMIGMMAkGA1Ud
EwQCMAAwDgYDVR0PAQH/BAQDAgeAMBMGA1UdJQQMMAoGCCsGAQUFBwMBMBoGA1Ud
EQQTMBGCCWxvY2FsaG9zdIcEfwAAATAdBgNVHQ4EFgQUa33MqseFRyrSyIMGVazG
caW90YUwHwYDVR0jBBgwFoAUDwYVk0VeemY884c5Bo5RAoEgPIowCgYIKoZIzj0E
AwIDSAAwRQIgbL0POjVmpkhcWaqLhfWrL4EaBDhqlOJK8kOUxzWmfB4CIQCpPZ0S
DqE2ZqgUJp5N2ifr/SbpMquybZRCButrIfgBKQ==
-----END CERTIFICATE-----
"""

    /// The private key of the server certificate
    static let serverKeyPEM = """
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgoZcILxM5SpseX+Fy
vl69VOyz512bCuGQOG2b+ytO9syhRANCAAR9As2BuLqmJ6lL5VMAGweWcIymFoKm
ema1TeKEghOmyZiKEoVGbUiXFZLsoDyd1vkpSI9/5V/wG3wJ1yFkwwlc
-----END PRIVATE KEY-----
"""

    /// The TLS configuration for a test server
    static func serverConfiguration() throws -> TLSConfiguration {
        let certificate = try NIOSSLCertificate(bytes: Array(serverPEM.utf8), format: .pem)
        let key = try NIOSSLPrivateKey(bytes: Array(serverKeyPEM.utf8), format: .pem)
        return .makeServerConfiguration(certificateChain: [.certificate(certificate)], privateKey: .privateKey(key))
    }

    /// The TLS configuration for a client which trusts the test certificate authority
    static func clientConfiguration() throws -> TLSConfiguration {
        let authority = try NIOSSLCertificate(bytes: Array(authorityPEM.utf8), format: .pem)
        var configuration = TLSConfiguration.makeClientConfiguration()
        configuration.trustRoots = .certificates([authority])
        return configuration
    }
}
