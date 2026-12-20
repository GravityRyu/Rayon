# swift-nio-ssh vendor

Source: [mizorewww/swift-nio-ssh](https://github.com/mizorewww/swift-nio-ssh)
at revision `c6282c05103042b5f904dd5cd40a7953829aa4a0`.

This vendor contains the upstream `Sources/NIOSSH` library and `LICENSE.txt`.
Its `Package.swift` retains the upstream platforms, library dependencies,
strict-concurrency settings, and `MemberImportVisibility`, while omitting
executables, tests, and the documentation plugin. The local change in
`Sources/NIOSSH/Key Exchange/SSHKeyExchangeStateMachine.swift` allows OpenSSH
AEAD ciphers to negotiate without a separate MAC. Keep this change when
refreshing the library until the upstream fork handles it.
