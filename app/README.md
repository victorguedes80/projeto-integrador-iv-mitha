# App MITHA (Flutter)

App de monitoramento da irrigação automática, seguindo as telas do Figma **Mitha Mobile App**:
Login · Painel (com estados) · Histórico · Irrigações · Alertas · Detalhe do evento · Configurações,
em modo claro e escuro (segue o tema do celular).

Os dados vêm do backend em `https://mitha-broker.chilecentral.cloudapp.azure.com/api`
(ver `../backend/README.md`). O Painel e os Alertas se atualizam sozinhos (30 s e 1 min).
Há também um **modo demonstração** ("Ver demonstração" na tela de login) com os dados de exemplo do Figma,
útil para apresentar sem depender do ESP32.

## Requisitos

- Flutter **3.32 ou mais recente** (`flutter --version`)
- Android Studio (para o emulador e o SDK do Android) ou um celular Android com depuração USB

## Primeira vez (gerar as pastas android/ e ios/)

O repositório guarda só o código (`lib/`, `assets/`, `test/`, `pubspec.yaml`). As pastas de plataforma
são geradas pelo Flutter:

```bash
cd app
flutter create --org br.mitha --project-name mitha --platforms android,ios .
flutter pub get
```

O `flutter create .` **não sobrescreve** os arquivos que já existem; só cria os que faltam.

### Permissão de internet no Android

Abra `android/app/src/main/AndroidManifest.xml` e confira se existe, antes de `<application`, a linha:

```xml
<uses-permission android:name="android.permission.INTERNET"/>
```

Se não existir, acrescente. Sem ela, o app instalado pelo APK não acessa a API (no `flutter run` funciona
porque o modo debug já inclui a permissão).

## Rodar

```bash
flutter run                      # no emulador ou celular conectado
flutter test                     # testes dos modelos e do modo demonstração
```

Para apontar para outro servidor sem mexer no código:

```bash
flutter run --dart-define=API_URL=https://outro-dominio/api
```

## Gerar o APK para instalar no celular

```bash
flutter build apk --release
```

O arquivo sai em `build/app/outputs/flutter-apk/app-release.apk`. Envie para o celular e instale
(o Android pede para permitir "instalar apps desconhecidos").

## Login

As contas são criadas no servidor (não há cadastro pelo app):

```bash
docker compose exec backend python -m app.criar_usuario seu@email
```

## Estrutura

```
lib/
  main.dart                 tema claro/escuro, decide entre Login e o app
  state/sessao.dart         token salvo, API real ou demonstração, sair
  api/
    mitha_api.dart          cliente HTTP do backend
    demo_api.dart           dados de exemplo (modo demonstração)
    models.dart             modelos das respostas da API
  screens/
    login_screen.dart       00_Login
    shell.dart              barra inferior (NavBar) com contador de alertas
    painel_screen.dart      01_Painel
    historico_screen.dart   02_Histórico
    irrigacoes_screen.dart  03_Irrigações
    alertas_screen.dart     04_Alertas
    configuracoes_screen.dart 05_Configurações
    detalhe_screen.dart     06_Detalhe do evento
  widgets/                  componentes do Figma (SensorCard, StatusCard, IrrigationItem, AlertItem, Tag...)
  theme/                    variáveis e estilos de texto do Figma
  util/formatos.dart        números e datas em português
assets/icons/               ícones exportados do Figma (SVG)
```

## Mapeamento Figma → código

| Figma | Código |
|---|---|
| Coleção Cores (Claro/Escuro) | `MithaColors` + `buildMithaTheme` |
| Estilos de texto | `TextTheme` (headlineMedium, titleLarge, titleMedium, bodyMedium, bodySmall) |
| Card/StatusSistema (Em espera, Irrigando, Sem dados do clima, Offline) | `StatusCard` |
| Card/Sensor (Normal, Atenção, Erro, Sem dados) | `SensorCard` |
| Item/Irrigacao (Fuzzy, Sem efeito) | `IrrigationItem` |
| Item/Alerta (Severidade × Lido) | `AlertItem` |
| Tag, Badge/Conexao | `MithaTag`, `ConnectionBadge` |
| Chip/Periodo, Seletor/Sensor, Switch | `ChoiceChip`, `DropdownMenu`, `Switch` (estilizados no tema) |
| NavBar | `NavigationBar` em `shell.dart` |

## Ainda não incluído

- **Notificações push** (Firebase Cloud Messaging): o backend já está pronto para enviar; falta criar o
  projeto no Firebase, adicionar `firebase_core`/`firebase_messaging` e registrar o token em
  `POST /dispositivos/fcm-token`.
