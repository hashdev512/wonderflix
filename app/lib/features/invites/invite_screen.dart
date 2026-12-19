import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/error_text.dart';
import '../../app/theme.dart';
import '../../core/social/invite_api.dart';
import '../../core/social/invite_models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/form_factor.dart';
import '../auth/password_login_form.dart';
import '../auth/session_controller.dart';
import '../social/social_providers.dart';
import 'invite_code_parser.dart';
import 'invite_labels.dart';

const _labelStyle = TextStyle(
  color: WfColors.creamMuted,
  fontSize: 12.5,
  fontWeight: FontWeight.w600,
);

const _mutedStyle = TextStyle(
  color: WfColors.creamMuted,
  fontSize: 13,
  height: 1.45,
);

/// Pagina pubblica di riscatto di un invito (`/invite` e `/invite/:code`).
/// Accessibile anche senza sessione; il redirect del router non la intercetta.
class InviteScreen extends ConsumerStatefulWidget {
  const InviteScreen({
    super.key,
    required this.initialCode,
  });

  /// Codice letto dalla rotta; `null` mostra la schermata di inserimento codice.
  final String? initialCode;

  @override
  ConsumerState<InviteScreen> createState() => _InviteScreenState();
}

class _InviteScreenState extends ConsumerState<InviteScreen> {
  final _codeController = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _email = TextEditingController();
  final _discord = TextEditingController();

  bool _loadingInvite = false;
  PublicInvite? _invite;
  InviteFailure? _loadFailure;
  InviteFailure? _fatalFailure;

  String? _codeError;
  String? _usernameError;
  String? _passwordError;
  String? _confirmError;
  String? _emailError;
  String? _discordError;
  String? _formError;

  bool _obscured = true;
  bool _busy = false;

  /// Credenziali dell'account appena creato: evita un secondo `redeemInvite`
  /// quando l'accesso automatico fallisce o l'utente era già connesso.
  ({String username, String password})? _createdCredentials;
  bool _wasSignedInAtRedeem = false;
  String? _signInError;

  @override
  void initState() {
    super.initState();
    if (widget.initialCode != null) {
      _loadingInvite = true;
      unawaited(_loadInvite(widget.initialCode!));
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    _username.dispose();
    _password.dispose();
    _confirm.dispose();
    _email.dispose();
    _discord.dispose();
    super.dispose();
  }

  Future<void> _loadInvite(String rawCode) async {
    final code = rawCode.trim();
    if (code.isEmpty) {
      setState(() {
        _loadingInvite = false;
        _loadFailure = InviteFailure.invalidInvite;
      });
      return;
    }
    try {
      final invite = await ref.read(inviteApiProvider).getPublicInvite(code);
      if (!mounted) return;
      setState(() {
        _loadingInvite = false;
        _invite = invite;
      });
    } on InviteException catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingInvite = false;
        _loadFailure = error.failure;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _loadingInvite = false;
        _loadFailure = InviteFailure.network;
      });
    }
  }

  void _continueWithCode() {
    final code = parseInviteCode(_codeController.text);
    if (code == null) {
      setState(() {
        _codeError = inviteFailureText(
          AppLocalizations.of(context),
          InviteFailure.invalidInvite,
        );
      });
      return;
    }
    setState(() => _codeError = null);
    context.go('/invite/${Uri.encodeComponent(code)}');
  }

  void _clearFormErrors() {
    _usernameError = null;
    _passwordError = null;
    _confirmError = null;
    _emailError = null;
    _discordError = null;
    _formError = null;
  }

  Future<void> _submit(PublicInvite invite) async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final username = _username.text.trim();
    final password = _password.text;
    final confirm = _confirm.text;

    setState(() {
      _clearFormErrors();
      if (username.isEmpty) {
        _usernameError = l.inviteErrorUsernameRequired;
      }
      if (password.length < invite.minPasswordLength) {
        _passwordError = l.accountPasswordTooShort;
      } else if (confirm != password) {
        _confirmError = l.accountPasswordsDiffer;
      }
    });
    if (_usernameError != null ||
        _passwordError != null ||
        _confirmError != null) {
      return;
    }

    final emailText = invite.channels.email ? _email.text.trim() : '';
    final discordText = invite.channels.discord ? _discord.text.trim() : '';
    final wasSignedIn = ref.read(sessionControllerProvider) is SessionSignedIn;

    setState(() => _busy = true);
    final RedeemInviteResult result;
    try {
      result = await ref.read(inviteApiProvider).redeemInvite(
            invite.code,
            username: username,
            password: password,
            email: emailText.isEmpty ? null : emailText,
            discord: discordText.isEmpty ? null : discordText,
            language: language,
          );
    } on InviteException catch (error) {
      if (!mounted) return;
      final message = inviteFailureText(l, error.failure);
      setState(() {
        _busy = false;
        switch (error.failure) {
          case InviteFailure.invalidUsername || InviteFailure.usernameTaken:
            _usernameError = message;
          case InviteFailure.weakPassword:
            _passwordError = message;
          case InviteFailure.invalidEmail:
            _emailError = message;
          case InviteFailure.invalidDiscord || InviteFailure.memberNotFound:
            _discordError = message;
          case InviteFailure.inviteExpired ||
                InviteFailure.inviteExhausted ||
                InviteFailure.inviteRevoked ||
                InviteFailure.templateMissing:
            _fatalFailure = error.failure;
          case _:
            _formError = message;
        }
      });
      return;
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _formError = inviteFailureText(l, InviteFailure.network);
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _createdCredentials = (username: result.username, password: password);
      _wasSignedInAtRedeem = wasSignedIn;
      _signInError = null;
      if (wasSignedIn) _busy = false;
    });

    if (!wasSignedIn) {
      await _attemptSignIn(result.username, password);
    }
  }

  Future<void> _attemptSignIn(String username, String password) async {
    final session = ref.read(sessionControllerProvider.notifier);
    try {
      if (_wasSignedInAtRedeem) {
        await session.switchAccountWithPassword(username, password);
      } else {
        session.prepareLogin();
        await session.loginWithPassword(username, password);
      }
      // `sessionRedirect` lascia passare `/invite/*`: serve uscire a mano.
      if (mounted) context.go('/home');
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _signInError = describeError(AppLocalizations.of(context), error);
        _busy = false;
      });
    }
  }

  Future<void> _retrySignIn() async {
    final created = _createdCredentials;
    if (_busy || created == null) return;
    setState(() {
      _busy = true;
      _signInError = null;
    });
    await _attemptSignIn(created.username, created.password);
  }

  Widget _fieldLabel(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Text(text, style: _labelStyle),
      );

  Widget _buildCodeEntry(AppLocalizations l) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l.inviteCodeTitle, style: WfText.display(28)),
          const SizedBox(height: 10),
          Text(l.inviteCodeHint, style: _mutedStyle),
          const SizedBox(height: 18),
          _fieldLabel(l.inviteCodePlaceholder),
          TextField(
            key: const Key('invite-code-input'),
            controller: _codeController,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _continueWithCode(),
            decoration: InputDecoration(
              errorText: _codeError,
              errorMaxLines: 2,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('invite-continue'),
            onPressed: _continueWithCode,
            child: Text(l.inviteContinue),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const Key('invite-back-to-login'),
            onPressed: () => context.go('/login'),
            child: Text(l.inviteBackToLogin),
          ),
        ],
      );

  Widget _buildFailure(AppLocalizations l, InviteFailure failure) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l.inviteTitle, style: WfText.display(28)),
          const SizedBox(height: 16),
          ErrorBanner(inviteFailureText(l, failure)),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('invite-try-another'),
            onPressed: () => context.go('/invite'),
            child: Text(l.inviteTryAnother),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const Key('invite-back-to-login'),
            onPressed: () => context.go('/login'),
            child: Text(l.inviteBackToLogin),
          ),
        ],
      );

  Widget _buildCreated(
    AppLocalizations l,
    ({String username, String password}) created,
  ) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l.inviteCreatedTitle, style: WfText.display(28)),
          const SizedBox(height: 10),
          Text(l.inviteCreatedSubtitle(created.username), style: _mutedStyle),
          if (_signInError != null) ...[
            const SizedBox(height: 14),
            _Notice(l.inviteSignInFailed, icon: LucideIcons.circleAlert),
            const SizedBox(height: 10),
            ErrorBanner(_signInError!),
          ],
          const SizedBox(height: 18),
          FilledButton(
            key: const Key('invite-sign-in-as'),
            onPressed: _busy ? null : () => unawaited(_retrySignIn()),
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: WfColors.bg,
                    ),
                  )
                : Text(l.inviteSignInAs(created.username)),
          ),
          const SizedBox(height: 8),
          if (_wasSignedInAtRedeem)
            TextButton(
              key: const Key('invite-back-to-app'),
              onPressed: _busy ? null : () => context.go('/home'),
              child: Text(l.inviteBackToApp),
            )
          else
            TextButton(
              key: const Key('invite-back-to-login'),
              onPressed: _busy ? null : () => context.go('/login'),
              child: Text(l.inviteBackToLogin),
            ),
        ],
      );

  Widget _buildRedeemForm(
    AppLocalizations l,
    PublicInvite invite,
    SessionState session,
  ) {
    final hasExtraContact = invite.channels.email || invite.channels.discord;
    return AutofillGroup(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l.inviteTitle, style: WfText.display(28)),
          const SizedBox(height: 14),
          if (session is SessionSignedIn) ...[
            _Notice(
              l.inviteSignedInNotice(session.user.name),
              icon: LucideIcons.userCheck,
              actionLabel: l.inviteBackToApp,
              actionKey: const Key('invite-back-to-app'),
              onAction: () => context.go('/home'),
            ),
            const SizedBox(height: 10),
          ],
          if (invite.userDurationMinutes case final minutes?) ...[
            _Notice(
              l.inviteTemporaryNotice(formatInviteDurationMinutes(l, minutes)),
              icon: LucideIcons.clock,
            ),
            const SizedBox(height: 10),
          ],
          if (invite.linkExpiresAt case final expiresAt?) ...[
            _Notice(
              l.inviteLinkExpiresNotice(
                formatTimeUntil(l, expiresAt, clock.now()),
              ),
              icon: LucideIcons.hourglass,
            ),
            const SizedBox(height: 10),
          ],
          if (_formError != null) ...[
            ErrorBanner(_formError!),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 4),
          _fieldLabel(l.inviteUsernameLabel),
          TextField(
            key: const Key('invite-username'),
            controller: _username,
            autofocus: true,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.newUsername],
            decoration: InputDecoration(
              errorText: _usernameError,
              errorMaxLines: 2,
            ),
          ),
          const SizedBox(height: 12),
          _fieldLabel(l.invitePasswordLabel),
          TextField(
            key: const Key('invite-password'),
            controller: _password,
            obscureText: _obscured,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.newPassword],
            decoration: InputDecoration(
              errorText: _passwordError,
              errorMaxLines: 2,
              suffixIcon: IconButton(
                key: const Key('invite-password-eye'),
                tooltip: _obscured ? l.loginShowPassword : l.loginHidePassword,
                icon: Icon(
                  _obscured ? LucideIcons.eye : LucideIcons.eyeOff,
                  size: 18,
                ),
                onPressed: () => setState(() => _obscured = !_obscured),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _fieldLabel(l.inviteConfirmPasswordLabel),
          TextField(
            key: const Key('invite-confirm-password'),
            controller: _confirm,
            obscureText: _obscured,
            textInputAction:
                hasExtraContact ? TextInputAction.next : TextInputAction.done,
            autofillHints: const [AutofillHints.newPassword],
            onSubmitted:
                hasExtraContact ? null : (_) => unawaited(_submit(invite)),
            decoration: InputDecoration(
              errorText: _confirmError,
              errorMaxLines: 2,
            ),
          ),
          if (invite.channels.email) ...[
            const SizedBox(height: 12),
            _fieldLabel(l.inviteEmailOptionalLabel),
            TextField(
              key: const Key('invite-email'),
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              textInputAction: invite.channels.discord
                  ? TextInputAction.next
                  : TextInputAction.done,
              autofillHints: const [AutofillHints.email],
              onSubmitted: invite.channels.discord
                  ? null
                  : (_) => unawaited(_submit(invite)),
              decoration: InputDecoration(
                helperText: l.inviteEmailHelper,
                helperMaxLines: 2,
                errorText: _emailError,
                errorMaxLines: 2,
              ),
            ),
          ],
          if (invite.channels.discord) ...[
            const SizedBox(height: 12),
            _fieldLabel(l.inviteDiscordOptionalLabel),
            TextField(
              key: const Key('invite-discord'),
              controller: _discord,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => unawaited(_submit(invite)),
              decoration: InputDecoration(
                helperText: l.inviteDiscordHelper,
                helperMaxLines: 2,
                errorText: _discordError,
                errorMaxLines: 2,
              ),
            ),
          ],
          const SizedBox(height: 18),
          FilledButton(
            key: const Key('invite-submit'),
            onPressed: _busy ? null : () => unawaited(_submit(invite)),
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: WfColors.bg,
                    ),
                  )
                : Text(l.inviteCreateAccount),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const Key('invite-back-to-login'),
            onPressed: _busy
                ? null
                : () => context
                    .go(session is SessionSignedIn ? '/home' : '/login'),
            child: Text(
              session is SessionSignedIn
                  ? l.inviteBackToApp
                  : l.inviteBackToLogin,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final compact = FormFactor.of(context).compact;
    final session = ref.watch(sessionControllerProvider);

    final Widget panelContent;
    if (widget.initialCode == null) {
      panelContent = _buildCodeEntry(l);
    } else if (_loadingInvite) {
      panelContent = Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(height: 14),
            Text(l.inviteChecking, style: _mutedStyle),
          ],
        ),
      );
    } else if (_loadFailure case final failure?) {
      panelContent = _buildFailure(l, failure);
    } else if (_createdCredentials case final created?) {
      panelContent = _buildCreated(l, created);
    } else if (_fatalFailure case final failure?) {
      panelContent = _buildFailure(l, failure);
    } else {
      panelContent = _buildRedeemForm(l, _invite!, session);
    }

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(compact ? 16 : 32),
          child: Flex(
            direction: compact ? Axis.vertical : Axis.horizontal,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: compact
                ? CrossAxisAlignment.stretch
                : CrossAxisAlignment.center,
            children: [
              Align(
                child: Image.asset(
                  'assets/brand/logo.png',
                  width: compact ? 200 : 280,
                ),
              ),
              const SizedBox(width: 56, height: 24),
              Container(
                key: const Key('invite-panel'),
                width: compact ? null : 420,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: WfColors.surface,
                  border: Border.all(color: WfColors.border),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: panelContent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(
    this.message, {
    required this.icon,
    this.actionLabel,
    this.actionKey,
    this.onAction,
  });

  final String message;
  final IconData icon;
  final String? actionLabel;
  final Key? actionKey;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: WfColors.surfaceHigh,
        border: Border.all(color: WfColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: WfColors.cream),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  message,
                  style: const TextStyle(
                    color: WfColors.creamMuted,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
                if (actionLabel != null && onAction != null) ...[
                  const SizedBox(height: 4),
                  TextButton(
                    key: actionKey,
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: onAction,
                    child: Text(actionLabel!),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
