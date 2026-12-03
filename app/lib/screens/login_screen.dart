import 'package:material_ui/material_ui.dart';

import '../api/mitha_api.dart';
import '../state/sessao.dart';
import '../theme/mitha_colors.dart';
import '../theme/mitha_tokens.dart';
import '../widgets/mitha_icon.dart';

/// Tela Figma: 00_Login.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _senha = TextEditingController();
  bool _enviando = false;
  String? _erro;

  @override
  void dispose() {
    _email.dispose();
    _senha.dispose();
    super.dispose();
  }

  Future<void> _entrar() async {
    if (_email.text.trim().isEmpty || _senha.text.isEmpty) {
      setState(() => _erro = 'Preencha e-mail e senha.');
      return;
    }
    setState(() {
      _enviando = true;
      _erro = null;
    });
    try {
      await SessaoScope.ler(context).entrar(_email.text, _senha.text);
    } on ApiException catch (e) {
      if (mounted) setState(() => _erro = e.mensagem);
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  void _esqueci() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Esqueci minha senha'),
        content: const Text(
            'Peça a um integrante da equipe para redefinir sua senha na VM com o comando:\n\n'
            'docker compose exec backend python -m app.criar_usuario seu@email'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Entendi'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = MithaColors.of(context);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(MithaSpacing.tela),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(child: IconBubble(MithaIcons.gota, color: c.primaria, size: 80, iconSize: 40)),
                const SizedBox(height: MithaSpacing.lg),
                Text('MITHA', textAlign: TextAlign.center, style: t.headlineMedium),
                const SizedBox(height: MithaSpacing.xs),
                Text('Acompanhe a irrigação do seu tomateiro',
                    textAlign: TextAlign.center, style: t.bodyMedium!.copyWith(color: c.textoSec)),
                const SizedBox(height: MithaSpacing.xxl),
                Text('E-mail', style: t.labelMedium),
                const SizedBox(height: MithaSpacing.xs),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(hintText: 'seu@email.com'),
                ),
                const SizedBox(height: MithaSpacing.md),
                Text('Senha', style: t.labelMedium),
                const SizedBox(height: MithaSpacing.xs),
                TextField(
                  controller: _senha,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _entrar(),
                  decoration: const InputDecoration(hintText: '••••••••'),
                ),
                if (_erro != null) ...[
                  const SizedBox(height: MithaSpacing.md),
                  Text(_erro!, style: t.bodyMedium!.copyWith(color: c.erro)),
                ],
                const SizedBox(height: MithaSpacing.lg),
                FilledButton(
                  onPressed: _enviando ? null : _entrar,
                  child: _enviando
                      ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: c.cartao))
                      : const Text('Entrar'),
                ),
                const SizedBox(height: MithaSpacing.sm),
                TextButton(onPressed: _esqueci, child: const Text('Esqueci minha senha')),
                TextButton(
                  onPressed: () => SessaoScope.ler(context).entrarDemo(),
                  child: Text('Ver demonstração (sem login)', style: t.bodyMedium!.copyWith(color: c.textoSec)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
