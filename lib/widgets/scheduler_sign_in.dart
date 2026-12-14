import 'dart:io' show Platform;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Firebase keeps the owner signed in on the device. Do not store the password
/// in application preferences or log the user's input.
class SchedulerSignIn extends StatefulWidget {
  const SchedulerSignIn({super.key, required this.child});
  final Widget child;

  @override
  State<SchedulerSignIn> createState() => _SchedulerSignInState();
}

class _SchedulerSignInState extends State<SchedulerSignIn> {
  late final FirebaseAuth _auth = FirebaseAuth.instance;
  late final Stream<User?> _users = _auth.authStateChanges();
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _message;
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run({bool reset = false}) async {
    if (_busy) return;
    final email = _email.text.trim();
    if (!email.contains('@') || (!reset && _password.text.isEmpty)) {
      setState(
        () => _message = reset ? '이메일을 입력해 주세요.' : '이메일과 비밀번호를 입력해 주세요.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (reset) {
        await _auth.sendPasswordResetEmail(email: email);
        if (mounted) setState(() => _message = '등록된 계정이면 비밀번호 설정 메일이 도착해요.');
      } else {
        await _auth.signInWithEmailAndPassword(
          email: email,
          password: _password.text,
        );
        if (mounted) _password.clear();
        if (Platform.isAndroid) {
          try {
            await const MethodChannel(
              'tta/scheduler',
            ).invokeMethod<void>('authReady');
          } on PlatformException {
            // Login succeeded; Android's scheduled sync can retry the notification.
          }
        }
      }
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      setState(
        () => _message = switch (e.code) {
          'network-request-failed' => '인터넷 연결을 확인하고 다시 시도해 주세요.',
          'too-many-requests' => '잠시 기다린 뒤 다시 시도해 주세요.',
          'operation-not-allowed' => '스케줄러 로그인 설정을 확인해 주세요.',
          _ when reset => '등록된 계정이면 비밀번호 설정 메일이 도착해요.',
          _ => '이메일과 스케줄러 비밀번호를 확인해 주세요.',
        },
      );
    } catch (_) {
      if (mounted) setState(() => _message = '로그인 연결을 다시 시도해 주세요.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
    stream: _users,
    builder: (context, snapshot) {
      if (snapshot.data != null) return widget.child;
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '스케줄러 연결',
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 12),
                      const Text('이 기기에서 처음 한 번만 로그인하면 계획과 메모가 동기화돼요.'),
                      const SizedBox(height: 24),
                      TextField(
                        controller: _email,
                        autofillHints: const [AutofillHints.username],
                        enabled: !_busy,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: '이메일'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _password,
                        enabled: !_busy,
                        obscureText: true,
                        autofillHints: const [AutofillHints.password],
                        onSubmitted: (_) => _run(),
                        decoration: const InputDecoration(
                          labelText: '스케줄러 비밀번호',
                        ),
                      ),
                      if (_message != null) ...[
                        const SizedBox(height: 12),
                        Semantics(liveRegion: true, child: Text(_message!)),
                      ],
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: _busy ? null : () => _run(),
                        child: Text(_busy ? '연결 중…' : '로그인'),
                      ),
                      TextButton(
                        onPressed: _busy ? null : () => _run(reset: true),
                        child: const Text('비밀번호 처음 설정 / 재설정'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
