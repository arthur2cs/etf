import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

/// A [http.BaseClient] that attaches Google OAuth headers to every request,
/// so it can be used with the `googleapis` package clients (SheetsApi,
/// DriveApi, ...).
///
/// The headers are asked from [GoogleSignInAccount.authHeaders] on every
/// request rather than once at sign-in: an access token only lasts about an
/// hour, and Android often keeps the app alive in the background much
/// longer than that (reopening it doesn't sign in again). google_sign_in
/// returns its cached token while it's valid and refreshes it otherwise, so
/// this costs nothing in the common case.
class GoogleAuthClient extends http.BaseClient {
  final GoogleSignInAccount _account;
  final http.Client _inner = http.Client();

  GoogleAuthClient(this._account);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    request.headers.addAll(await _account.authHeaders);
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}
