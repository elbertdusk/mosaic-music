import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:mosaic/core/google_identity.dart';

class Driver extends Fake implements GoogleSignInPlatform {
  InitParameters? setup;
  bool cancel = false;
  int calls = 0;
  int savedCalls = 0;
  bool hasSaved = true;

  @override
  Future<AuthenticationResults?> attemptLightweightAuthentication(
    AttemptLightweightAuthenticationParameters params,
  ) async {
    savedCalls++;
    if (!hasSaved) return null;
    return const AuthenticationResults(
      user: GoogleSignInUserData(email: 'test@example.invalid', id: 'saved'),
      authenticationTokens: AuthenticationTokenData(idToken: 'saved-identity'),
    );
  }

  bool prompted = false;
  @override
  Future<void> init(InitParameters params) async {
    setup = params;
  }

  @override
  bool supportsAuthenticate() => true;
  @override
  Future<AuthenticationResults> authenticate(
    AuthenticateParameters params,
  ) async {
    calls++;
    if (cancel) {
      throw const GoogleSignInException(
        code: GoogleSignInExceptionCode.canceled,
        description: 'private details',
      );
    }
    return const AuthenticationResults(
      user: GoogleSignInUserData(
        email: 'fixture@example.invalid',
        id: 'fixture',
      ),
      authenticationTokens: AuthenticationTokenData(idToken: 'identity'),
    );
  }

  @override
  Future<ClientAuthorizationTokenData?> clientAuthorizationTokensForScopes(
    ClientAuthorizationTokensForScopesParameters params,
  ) async {
    prompted = params.request.promptIfUnauthorized;
    return const ClientAuthorizationTokenData(accessToken: 'access');
  }
}

void main() {
  const web = '1-web.apps.googleusercontent.com';
  const apple = '1-mobile.apps.googleusercontent.com';
  for (final ios in [false, true]) {
    test(
      'explicit ${ios ? 'iOS' : 'Android'} selection uses a fresh challenge and one exchange',
      () async {
        final driver = Driver();
        final picker = GooglePicker(driver, ios: ios);
        int exchanges = 0;
        for (final challenge in ['first', 'second']) {
          await picker.select(
            web: web,
            apple: apple,
            nonce: () => challenge,
            exchange: (id, access, raw) async {
              expect(raw, challenge);
              expect(
                driver.setup!.nonce,
                sha256.convert(raw.codeUnits).toString(),
              );
              expect(driver.setup!.serverClientId, web);
              expect(driver.setup!.clientId, ios ? apple : isNull);
              expect(id, 'identity');
              expect(access, ios ? 'access' : isNull);
              exchanges++;
            },
          );
        }
        expect(driver.calls, 2);
        expect(exchanges, 2);
        expect(driver.prompted, isFalse);
      },
    );
  }
  test(
    'saved sign-in only runs on request and still requires verified exchange',
    () async {
      final driver = Driver();
      final picker = GooglePicker(driver, ios: false);
      int exchanged = 0;
      Future<void> run() => picker.select(
        web: web,
        apple: '',
        nonce: () => 'attempt',
        useSavedAccount: true,
        exchange: (identity, access, nonce) async {
          expect(identity, 'saved-identity');
          expect(access, isNull);
          expect(nonce, 'attempt');
          expect(
            driver.setup!.nonce,
            sha256.convert(nonce.codeUnits).toString(),
          );
          exchanged++;
        },
      );
      await run();
      driver.hasSaved = false;
      await expectLater(run(), throwsA(isA<NoSavedGoogleAccount>()));
      expect(exchanged, 1);
      expect(driver.savedCalls, 2);
      expect(driver.calls, 0);
    },
  );
  test(
    'provider configuration and cancellation are distinct, private details stay hidden',
    () {
      const developer = GoogleSignInException(
        code: GoogleSignInExceptionCode.canceled,
        description:
            'Developer console is not set up correctly (private details)',
      );
      expect(googleIssue(developer), contains('G02'));
      expect(googleIssue(developer), isNot(contains('private details')));
      expect(
        googleIssue(
          const GoogleSignInException(code: GoogleSignInExceptionCode.canceled),
        ),
        contains('G01'),
      );
    },
  );
  test('no session on cancellation, invalid IDs or repeated taps', () async {
    final d = Driver()..cancel = true;
    final picker = GooglePicker(d, ios: false);
    Future<void> tap(String id) => picker.select(
      web: id,
      apple: '',
      nonce: () => 'sample',
      exchange: (_, _, _) async => fail('Unexpected exchange'),
    );
    await expectLater(tap('wrong'), throwsA(isA<GoogleSetupRequired>()));
    expect(d.calls, 0);
    final first = expectLater(tap(web), throwsA(isA<GoogleSignInException>()));
    await expectLater(tap(web), throwsStateError);
    await first;
    expect(d.calls, 1);
    expect(d.savedCalls, 0);
    expect(
      googleIssue(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
          description: 'private details',
        ),
      ),
      isNot(contains('private details')),
    );
    for (final invalid in [
      '',
      'client.apps.googleusercontent.com',
      '$web.evil.invalid',
      'https://$web',
    ]) {
      expect(validGoogleClient(invalid), isFalse);
    }
  });
}
