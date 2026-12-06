import 'package:flutter/material.dart';
import '../core/palette.dart';
import '../auth/auth_service.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({
    super.key,
    required this.auth,
    required this.onAuthenticated,
  });

  final AuthService auth;
  final VoidCallback onAuthenticated;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final TextEditingController _identifier = TextEditingController();
  final TextEditingController _username = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _password = TextEditingController();

  bool _register = false;
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  Future<void> _submit() async {
    if (_busy) return;
    final password = _password.text;
    final username = _username.text.trim();
    final phone = _phone.text.trim();
    final identifier = _identifier.text.trim();

    if (password.isEmpty ||
        (_register && (username.isEmpty || phone.isEmpty)) ||
        (!_register && identifier.isEmpty)) {
      setState(() => _error = _register
          ? 'Заполните username, номер телефона и пароль.'
          : 'Введите username или номер телефона и пароль.');
      return;
    }
    if (_register &&
        !RegExp(r'^\+[1-9]\d{7,14}$')
            .hasMatch(phone.replaceAll(RegExp(r'[\s().-]'), ''))) {
      setState(() =>
          _error = 'Укажите номер в международном формате: +79991234567.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_register) {
        await widget.auth.register(username, password, phone: phone);
      } else {
        await widget.auth.login(identifier, password);
      }
      if (!mounted) return;
      widget.onAuthenticated();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _identifier.dispose();
    _username.dispose();
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = Pal.c(0xFFD45A83);
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Pal.c(0xFF09090D),
                    Pal.c(0xFF211019),
                    Pal.c(0xFF09090D)
                  ],
                  stops: [0, .52, 1],
                ),
              ),
            ),
          ),
          Positioned(
            top: -110,
            right: -90,
            child: _GlowOrb(size: 300, color: Pal.c(0x553D1730)),
          ),
          Positioned(
            bottom: -150,
            left: -100,
            child: _GlowOrb(size: 330, color: Pal.c(0x443F1727)),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 30, 22, 30),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 430),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(25, 30, 25, 22),
                    decoration: BoxDecoration(
                      color: Pal.c(0xE817151C),
                      borderRadius: BorderRadius.circular(30),
                      border:
                          Border.all(color: Pal.c(0xFF553044), width: 1),
                      boxShadow: [
                        BoxShadow(
                            color: Pal.c(0x5530001A),
                            blurRadius: 40,
                            offset: Offset(0, 18)),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'свяzь',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 38,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -1.5,
                            color: Pal.c(0xFFF4DCE5),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: 42,
                          height: 3,
                          margin: const EdgeInsets.symmetric(horizontal: 118),
                          decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        const SizedBox(height: 22),
                        Text(
                          _register ? 'Создать аккаунт' : 'С возвращением',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 22, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _register
                              ? 'Ваше личное пространство начинается здесь'
                              : 'Войдите, чтобы продолжить общение',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: colors.onSurfaceVariant, fontSize: 13),
                        ),
                        const SizedBox(height: 26),
                        if (_register) ...[
                          _field(
                            controller: _username,
                            label: 'Username',
                            hint: 'Например, timur',
                            icon: Icons.alternate_email_rounded,
                            enabled: !_busy,
                            next: TextInputAction.next,
                          ),
                          const SizedBox(height: 13),
                          _field(
                            controller: _phone,
                            label: 'Номер телефона',
                            hint: '+79991234567',
                            icon: Icons.phone_iphone_rounded,
                            enabled: !_busy,
                            keyboard: TextInputType.phone,
                            next: TextInputAction.next,
                          ),
                        ] else
                          _field(
                            controller: _identifier,
                            label: 'Username или номер телефона',
                            hint: '@username или +79991234567',
                            icon: Icons.person_outline_rounded,
                            enabled: !_busy,
                            next: TextInputAction.next,
                          ),
                        const SizedBox(height: 13),
                        TextField(
                          controller: _password,
                          enabled: !_busy,
                          obscureText: _obscure,
                          onSubmitted: (_) => _submit(),
                          decoration:
                              _decoration('Пароль', Icons.lock_outline_rounded)
                                  .copyWith(
                            suffixIcon: IconButton(
                              tooltip: _obscure
                                  ? 'Показать пароль'
                                  : 'Скрыть пароль',
                              icon: Icon(_obscure
                                  ? Icons.visibility_rounded
                                  : Icons.visibility_off_rounded),
                              onPressed: _busy
                                  ? null
                                  : () => setState(() => _obscure = !_obscure),
                            ),
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 14),
                          Text(_error!,
                              style:
                                  TextStyle(color: colors.error, fontSize: 13)),
                        ],
                        const SizedBox(height: 22),
                        SizedBox(
                          height: 54,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: Pal.c(0xFF9D2855),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16)),
                            ),
                            onPressed: _busy ? null : _submit,
                            child: _busy
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: Colors.white))
                                : Text(_register ? 'Создать аккаунт' : 'Войти',
                                    style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700)),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                    _register = !_register;
                                    _error = null;
                                  }),
                          child: Text(
                            _register
                                ? 'Уже есть аккаунт? Войти'
                                : 'Нет аккаунта? Зарегистрироваться',
                            style: TextStyle(color: Pal.c(0xFFE5A2BA)),
                          ),
                        ),
                        if (_register)
                          Text(
                            'Номер будет указан в вашем профиле. Ввод номера пока не подтверждается SMS.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                color: Pal.c(0xFF9E929A),
                                fontSize: 11,
                                height: 1.4),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _decoration(String label, IconData icon) => InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, color: Pal.c(0xFFD16A91), size: 20),
        filled: true,
        fillColor: Pal.c(0xFF211D25),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide(color: Pal.c(0xFF493441))),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide(color: Pal.c(0xFF493441))),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide(color: Pal.c(0xFFD45A83), width: 1.5)),
      );

  Widget _field({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    required bool enabled,
    TextInputType? keyboard,
    TextInputAction? next,
  }) =>
      TextField(
        controller: controller,
        enabled: enabled,
        keyboardType: keyboard,
        textInputAction: next,
        autocorrect: false,
        decoration: _decoration(label, icon).copyWith(hintText: hint),
      );
}

class _GlowOrb extends StatelessWidget {
  const _GlowOrb({required this.size, required this.color});
  final double size;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient:
                RadialGradient(colors: [color, color.withValues(alpha: 0)])),
      );
}
