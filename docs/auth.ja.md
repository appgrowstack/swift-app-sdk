# サインイン

アプリのサーバーがセッションを出すアプリのサインイン。AppleとGoogleは本人確認の手段で、利用者のidとトークンはアプリのサーバーが出す。

[English](auth.md)

## 機能

- **セッションはアプリのサーバーが発行する。** アプリのWorkerが、ユーザーのID・24時間のアクセストークン・端末ごとのリフレッシュトークンを発行する。要求はすべてアプリの独自ドメインに送るので、外の会社の認証サービスに届くかどうかに左右されない（たとえば中国本土からはGoogleのエンドポイントに届かない）
- **AppleとGoogleは本人確認の手段。** 端末がそれぞれのIDトークンを送り、サーバーが公開キーで検証して、今のアカウントにつなぐか、そのトークンが付いているアカウントでサインインする
- **Firebaseは移す間だけ。** Firebase Authenticationから移すアプリは、移し替えの間だけ `AuthenticationFirebase` のプロダクトを足す（FirebaseのSDKは使わない）。前のバージョンが端末に残したセッションをサーバーで交換し、ユーザーのIDをそのまま引き継ぐ

| 責務 | プロトコル（コア） | 具象（別ターゲット） |
|---|---|---|
| 資格情報の取得 | `CredentialProvider` | `AppleCredentialProvider` / `GoogleCredentialProvider` |
| セッション交換 | `Authenticator` | `SessionAuthenticator` |
| Bearerトークン | `AuthTokenProviding` | `SessionTokenProvider` |

これらを束ねる `@Observable` な **`AuthenticationStore`**（`@MainActor`）が `state` を公開し、画面はこれを観測する。サインインの後にアプリがすることは、アプリの責務とする。

### ターゲット構成

| ターゲット | 役割 | 外部依存 |
|---|---|---|
| **`Authentication`** | コア抽象（プロトコル・値型・`AuthenticationStore`） | **なし** |
| **`AuthenticationSession`** | アプリのサーバーのセッション：サインイン・つなぐ・再取得・キーチェーンへの保存・古いセッションの交換 | Foundation / Security（システム） |
| **`AuthenticationUI`** | SwiftUIビュー + Environment DI | SwiftUI（システム） |
| **`AuthenticationApple`** | Apple資格情報取得 | AuthenticationServices / CryptoKit（システム） |
| **`AuthenticationGoogle`** | Google資格情報取得 | GoogleSignIn |

SDKに依存するのは `AuthenticationGoogle` だけ。画面は `Authentication` と `AuthenticationUI` だけに依存するので、SwiftUIプレビューはほかに何も読み込まない。

## はじめに

### 1. 合成ルートで `AuthenticationStore` を作る

```swift
import SwiftUI
import Authentication
import AuthenticationUI
import AuthenticationSession
import AuthenticationApple

@main
struct MyApp: App {
    @State private var store: AuthenticationStore
    private let authenticator: SessionAuthenticator

    init() {
        authenticator = SessionAuthenticator(
            baseURL: URL(string: "https://api.example.com")!,   // A domain you own, not workers.dev.
            installID: { InstallID.current }                    // A UUID the app keeps in UserDefaults.
        )
        _store = State(initialValue: AuthenticationStore(
            authenticator: authenticator,
            credentialProviders: [AppleCredentialProvider()]
        ))
    }

    var body: some Scene {
        WindowGroup {
            AuthenticatedRootView(
                loading: { ProgressView() },
                unauthenticated: { ProgressView().task { try? await authenticator.establishSession() } },
                error: { error in Text(error.localizedDescription) },
                authenticated: { user in MainView(userID: user.id) }
            )
            .authenticationStore(store)
        }
    }
}
```

APIクライアントは `authenticator.tokenProvider` からBearerトークンを受け取る。

```swift
let token = try await authenticator.tokenProvider.requiredToken()
// After a 401, once:
let renewed = try await authenticator.tokenProvider.requiredToken(forceRefresh: true)
```

### 2. 画面（プレビュー可能・ベンダー非依存）

```swift
import SwiftUI
import Authentication
import AuthenticationUI

struct MainView: View {
    @Environment(\.authenticationStore) private var store
    let userID: String

    var body: some View {
        VStack {
            Text("Welcome, \(userID)")
            Button("Sign Out") { Task { try? await store?.signOut() } }
        }
    }
}

#Preview {
    MainView(userID: "preview")
        .authenticationStore(.previewUnauthenticated)
}
```

### 状態

`AuthenticationState` の遷移：

- `.checking` — 起動時に保存済みセッションを読んでいる
- `.unauthenticated` — セッションが無い
- `.authenticated(AuthUser)` — サインイン済み
- `.error(any Error)` — 交換に失敗した

### 起動時にセッションを確立する

`establishSession()` が、端末が誰としてサインインするかを決める。

1. 保存済みのセッションがあれば、それを使う。アクセストークンの期限が5分を切っていれば先に再取得する。再取得がサーバーに届かなくても、保存済みのセッションを使う
2. 無ければ、`LegacySessionSource` が前のバージョンのセッションを持っているとき、`/v1/auth/firebase` で交換する（持っている物に合わせて `{ idToken }` か `{ refreshToken }`）。ユーザーのIDは変わらない。**届かない・503など、やり直せば通るかもしれない失敗では、セッションを作らない**（作ると、その人の記録から外れる）。エラーを投げるので、あとでもう一度呼ぶ。サーバーが「二度と替えられない」と答えたとき（410 `account_deleted`、またはGoogleがリフレッシュトークンを断った401 `legacy_credential_rejected`）は、前のセッションを消して3に進む
3. どちらも無ければ、`/v1/auth/anonymous` で新しい匿名のセッションを作る。`SessionAuthenticator(…, anonymous: .disabled)`（サインインが任意のアプリ）では作らず、`AuthError.notAuthenticated` を投げる。Apple・Googleでサインインするまでサインアウトのまま

`store.signIn(with: .anonymous)` も同じ手順を通る。同時に呼ばれたときは1回の試みを分け合う。

### トークン

`SessionTokenProvider` は、期限が5分を切る前に `/v1/auth/refresh` で再取得する。同時に来た再取得は1つにまとめ、`forceRefresh: true` なら必ず再取得する。サーバーがリフレッシュトークンを断ったら、端末からセッションを消し、`authStateChanges()` が `nil` を流し、`AuthError.notAuthenticated` を投げる。早めに再取得しようとしてサーバーに届かなかったときは、まだ使えるトークンを返す。要求のタイムアウトは、指定しなければ20秒（`requestTimeout:`）。

### 匿名アカウントを引き継ぐ

`signIn` はセッションを置き換えるので、匿名ユーザーがAppleでサインインすると新しいユーザーIDになり、匿名アカウントのデータから離れる。`link` は今のアカウントに資格情報をつなぎ、IDを保つ。

```swift
do {
    try await store.link(using: .apple)
} catch AuthError.credentialAlreadyInUse(let collision) {
    // The person already has an account with this provider (typically from another device).
    // Switching to it changes the user id; ask before doing so.
    try await store.signIn(resolving: collision)
}
```

衝突は、衝突した資格情報そのものを持つ。サーバーはトークンを署名で検証するので、`signIn(resolving:)` はAppleのシートをもう一度出さずに、同じトークンでオーナーのアカウントにサインインする。`signInExisting` と同じく今のセッションを付けて送るので、サーバーは匿名の人をそのアカウントにまとめられる。資格情報を今の人につなぐことはない。その間にトークンの期限が切れていれば、ストアがプロバイダのシートを出して新しく取る。別の人に切り替えたら、前のセッションの端末をサーバーで無効にする。

`unlink(_:)` はつないだ手段を外す（`DELETE /v1/auth/identities/:provider`）。ユーザーIDは変わらない。

### 持っているアカウントにサインインする

「持っているアカウントに入る」画面では `signInExisting` を使う。`mode: "sign_in_existing"` を送り、その資格情報のアカウントがあればサインインする。無ければ何も作らず、何もつながず、今のセッションもそのまま。今のセッションを付けて送るので、サーバーは匿名の人をそのアカウントにまとめられる。

```swift
let found = try await store.signInExisting(using: .apple)
if !found { /* No account uses this Apple ID yet. */ }
```

切り替える前に本人に確認したいとき（アカウントがあると分かってから確認する）は `SessionAuthenticator.findExisting(with:)` を使う。`commit()` するまで端末のセッションは替わらない。本人が取り消せるように今のセッションは付けないので、匿名の人はまとめられない。

```swift
guard let pending = try await authenticator.findExisting(with: credential) else { return /* not found */ }
if await confirmReplace(pending.user) {
    try await pending.commit()
} else {
    await pending.cancel()   // revokes the session the server issued for the switch
}
```

### appgrowstackの人

アプリのサーバーがapp-authの `onSessionIssued` をappgrowstackにつなぐと、出すセッションに人（通信では `appgrowstack`、`{ person_id, merged, merged_from, user_token, user_token_until }`）が載る。`authenticator.person()` で読める。これをつなぐ型に渡すと、キャンペーン・実験・holdoutがインストールでなく人に付いていく。

```swift
if let person = await authenticator.person() {
    stack.adopt(AppGrowStackIdentity(personID: person.personID, merged: person.merged, mergedFrom: person.mergedFrom))
}
```

`authenticator.userToken()` は、AIの呼び出しに付けるユーザーのトークンを返す。残りが5分を切っていたら、セッションごと更新する。つなぐ型がトークンを求める所に渡す（`stack.talk(userToken: { try await authenticator.userToken() })`）。サインインしていなければ `nil` を返し、期限が切れたトークンを今は更新できない時はエラーを投げる。通信が無い時は `URLError` なので、Talkは `signedOut` でなく `offline` を返す。

更新したセッションに人が載っていない時は、最後の人を持ち続ける。サインアウトした後は `stack.forgetPerson()` を呼ぶ。次の人を `adopt` するのは、新しいセッションに替わった後にする。

### 消したアカウント

消したアカウントには、サーバーが410 `account_deleted` を返す。`AuthError.accountDeleted` として届く。消したアカウントの古いセッションは忘れ、代わりに新しい匿名のセッションを作る。

### サインアウト

`signOut()` はキーチェーンを先に消し、そのあと `/v1/auth/sign-out` で端末のキーの無効化をサーバーに頼む（届かなくてもよい）。オフラインでも動く。古いセッションも忘れるので、やり直すと古い人に戻らず、新しい匿名ユーザーになる。

### アカウントの削除

`store.deleteAccount()` はBearerトークンを付けて `DELETE /v1/account`（`accountDeletionPath:` で変えられる）を送り、サーバーが成功してからセッションを消す。Appleにつないだアカウントなら、先にAppleのシートを出して新しい認可コードを取り、`{ "appleAuthorizationCode": … }` として送る。サーバーはこれでAppleのトークンを無効にする（審査ガイドライン5.1.1(v)）。コードは1回きりで、5分ほどで切れるので、削除のときに取る。シートを閉じたら何も消さず、`AuthError.cancelled` を投げる。

### 拡張とセッションを分け合う

`KeychainSessionStore` は `kSecAttrAccessibleAfterFirstUnlock` で保存する。ウィジェットと分け合うときはアクセスグループを渡す。

```swift
SessionAuthenticator(
    baseURL: apiURL,
    installID: { InstallID.current },
    store: KeychainSessionStore(accessGroup: "TEAMID.com.example.shared")
)
```

キーチェーンの項目はアプリを消しても残るので、同じ端末で入れ直すと同じユーザーに戻る。セッションとして解釈できない項目は勝手に消さず `KeychainSessionStore.UndecodableItem` を投げる（`signOut()` で消える）。テストとプレビューは `InMemorySessionStore` を使う。

端末の保護されたデータが使えない間（再起動後に一度もロックを解いていない間や、ロック中の事前起動・バックグラウンドでの起動）は、キーチェーンが読めず、項目があるのに「見つからない」と答えることもある。`KeychainSessionStore` は「無い」と答える前に `ProtectedDataAvailability`（既定はUIKitを使わない `KeychainProtectedDataProbe`）に確認し、使えなければ `establishSession()` は新しいアカウントを作らず `ProtectedDataUnavailable` を投げる。`UIApplication.protectedDataDidBecomeAvailableNotification` の後にもう一度呼ぶ。

```swift
do {
    try await authenticator.establishSession()
} catch is ProtectedDataUnavailable {
    // Not signed out: the keychain is locked. Try again once it is not.
}
```

### Firebase Authenticationから移す

`AuthenticationFirebase` のプロダクトを足し、`FirebaseKeychainLegacySessionSource` を渡す。Firebase Authenticationがキーチェーンに残したリフレッシュトークンをFirebaseのSDKなしで読み、サーバーがGoogleで替える。

```swift
import AuthenticationFirebase

SessionAuthenticator(
    baseURL: apiURL,
    installID: { InstallID.current },
    legacySource: FirebaseKeychainLegacySessionSource(googleAppID: "1:1234567890:ios:abcdef")
)
```

交換は1回だけで、サーバーはFirebaseのuidをそのままユーザーIDにする。交換の後はキーチェーンの項目を消す。Firebaseを使ったことのないアプリは、このパッケージを入れない。

### 独自プロバイダ

`AuthProviderID` は拡張可能。`CredentialProvider` か `Authenticator` を実装すれば、ほかの手段も差し込める。
