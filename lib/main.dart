import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF0E1117),
        colorScheme: const ColorScheme.dark(primary: Color(0xFF1E88E5))),
    home: const Remote()));

class Remote extends StatefulWidget {
  const Remote({super.key});
  @override
  State<Remote> createState() => _RemoteState();
}

class _RemoteState extends State<Remote> {
  final ip = TextEditingController();
  final txt = TextEditingController();
  WebSocket? ws;
  String status = 'غير متصل';
  bool ok = false, scanning = false;
  String? token;
  SharedPreferences? p;
  int tab = 0;
  List<String> found = [];

  static const apps = {
    'YouTube': '111299001912',
    'Netflix': '3201907018807',
    'Prime Video': '3201910019365',
    'Disney+': '3201901017640',
    'Spotify': '3201606009684',
    'المتصفح': 'org.tizen.browser',
  };

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((x) {
      p = x;
      ip.text = x.getString('ip') ?? '';
      token = x.getString('token');
      setState(() {});
      if (ip.text.isNotEmpty) connect();
    });
  }

  Future<void> connect() async {
    ws?.close();
    final host = ip.text.trim();
    p?.setString('ip', host);
    setState(() {
      ok = false;
      status = 'جاري الاتصال... وافق على الطلب في التلفاز';
    });
    try {
      final name = base64Encode(utf8.encode('Phone Remote'));
      final tk = token != null ? '&token=$token' : '';
      final url =
          'wss://$host:8002/api/v2/channels/samsung.remote.control?name=$name$tk';
      final client = HttpClient()..badCertificateCallback = (c, h, pt) => true;
      ws = await WebSocket.connect(url, customClient: client)
          .timeout(const Duration(seconds: 10));
      ws!.listen((m) {
        try {
          final j = jsonDecode(m as String);
          if (j['event'] == 'ms.channel.connect') {
            final t = j['data']?['token'];
            if (t != null) {
              token = t.toString();
              p?.setString('token', token!);
            }
            setState(() {
              ok = true;
              status = 'متصل ✓';
              if (tab == 0) tab = 1;
            });
          }
        } catch (_) {}
      }, onDone: () {
        if (mounted) setState(() {
          ok = false;
          status = 'انقطع الاتصال';
        });
      });
    } catch (e) {
      setState(() => status = 'فشل الاتصال، تأكد من العنوان والشبكة');
    }
  }

  Future<void> scan() async {
    setState(() {
      scanning = true;
      found = [];
    });
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          final s = a.address;
          if (!(s.startsWith('192.168') || s.startsWith('10.') || s.startsWith('172.'))) continue;
          final base = s.substring(0, s.lastIndexOf('.') + 1);
          await Future.wait(List.generate(254, (n) async {
            final h = '$base${n + 1}';
            try {
              final sk = await Socket.connect(h, 8002,
                  timeout: const Duration(milliseconds: 700));
              sk.destroy();
              found.add(h);
            } catch (_) {}
          }));
        }
      }
    } catch (_) {}
    if (mounted) setState(() => scanning = false);
  }

  void send(Map m) => ws?.add(jsonEncode(m));

  void press(String k) {
    HapticFeedback.lightImpact();
    send({
      'method': 'ms.remote.control',
      'params': {
        'Cmd': 'Click',
        'DataOfCmd': k,
        'Option': 'false',
        'TypeOfRemote': 'SendRemoteKey'
      }
    });
  }

  void openApp(String id) => send({
        'method': 'ms.channel.emit',
        'params': {
          'event': 'ed.apps.launch',
          'to': 'host',
          'data': {'action_type': 'DEEP_LINK', 'appId': id}
        }
      });

  void typeText(String s) => send({
        'method': 'ms.remote.control',
        'params': {
          'Cmd': base64Encode(utf8.encode(s)),
          'DataOfCmd': 'base64',
          'TypeOfRemote': 'SendInputString'
        }
      });

  Widget kb(String k, {IconData? i, String? t, Color? c, double w = 76}) =>
      Padding(
        padding: const EdgeInsets.all(5),
        child: SizedBox(
          width: w,
          height: 56,
          child: FilledButton.tonal(
            style: FilledButton.styleFrom(
                backgroundColor: c ?? const Color(0xFF1C2330),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16))),
            onPressed: () => press(k),
            child: i != null
                ? Icon(i)
                : Text(t!,
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w600)),
          ),
        ),
      );

  Widget row(List<Widget> w) => Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: w);

  Widget connTab() => ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
            controller: ip,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
                labelText: 'عنوان IP للتلفاز',
                hintText: '192.168.1.20',
                border: OutlineInputBorder())),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: FilledButton(
                  onPressed: connect, child: const Text('اتصال'))),
          const SizedBox(width: 8),
          Expanded(
              child: FilledButton.tonal(
                  onPressed: scanning ? null : scan,
                  child: Text(scanning ? 'جاري البحث...' : 'بحث تلقائي'))),
        ]),
        const SizedBox(height: 12),
        for (final h in found)
          ListTile(
              leading: const Icon(Icons.tv),
              title: Text(h),
              subtitle: const Text('تلفاز محتمل، اضغط للاتصال'),
              onTap: () {
                ip.text = h;
                connect();
              }),
        const SizedBox(height: 12),
        Center(child: Text(status)),
      ]);

  Widget remoteTab() => ListView(padding: const EdgeInsets.all(12), children: [
        row([
          kb('KEY_POWER', i: Icons.power_settings_new, c: Colors.red.shade700),
          kb('KEY_SOURCE', i: Icons.input),
          kb('KEY_MUTE', i: Icons.volume_off),
        ]),
        const SizedBox(height: 10),
        Center(
            child: Column(children: [
          kb('KEY_UP', i: Icons.keyboard_arrow_up),
          Row(mainAxisSize: MainAxisSize.min, children: [
            kb('KEY_LEFT', i: Icons.keyboard_arrow_left),
            kb('KEY_ENTER', t: 'OK', c: const Color(0xFF1E88E5)),
            kb('KEY_RIGHT', i: Icons.keyboard_arrow_right),
          ]),
          kb('KEY_DOWN', i: Icons.keyboard_arrow_down),
        ])),
        row([
          kb('KEY_RETURN', i: Icons.arrow_back),
          kb('KEY_HOME', i: Icons.home),
          kb('KEY_MENU', i: Icons.menu),
        ]),
        const SizedBox(height: 14),
        row([
          Column(children: [
            const Text('الصوت'),
            kb('KEY_VOLUP', i: Icons.add),
            kb('KEY_VOLDOWN', i: Icons.remove),
          ]),
          Column(children: [
            const Text('القنوات'),
            kb('KEY_CHUP', i: Icons.add),
            kb('KEY_CHDOWN', i: Icons.remove),
          ]),
        ]),
      ]);

  Widget numsTab() => ListView(padding: const EdgeInsets.all(12), children: [
        for (final r in const [
          [1, 2, 3],
          [4, 5, 6],
          [7, 8, 9]
        ])
          row([for (final n in r) kb('KEY_$n', t: '$n')]),
        row([
          kb('KEY_PRECH', i: Icons.history),
          kb('KEY_0', t: '0'),
          kb('KEY_ENTER', t: 'OK'),
        ]),
      ]);

  Widget appsTab() => GridView.count(
        padding: const EdgeInsets.all(12),
        crossAxisCount: 2,
        childAspectRatio: 2.4,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        children: [
          for (final e in apps.entries)
            FilledButton.tonal(
                onPressed: () => openApp(e.value),
                child: Text(e.key,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600))),
        ],
      );

  Widget kbTab() => ListView(padding: const EdgeInsets.all(16), children: [
        const Text('افتح حقل الكتابة في التلفاز ثم اكتب هنا',
            textAlign: TextAlign.center),
        const SizedBox(height: 12),
        TextField(
            controller: txt,
            onChanged: typeText,
            decoration: const InputDecoration(
                hintText: 'اكتب النص...', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: FilledButton(
                  onPressed: () => press('KEY_ENTER'),
                  child: const Text('OK / بحث'))),
          const SizedBox(width: 8),
          Expanded(
              child: FilledButton.tonal(
                  onPressed: () {
                    txt.clear();
                    typeText('');
                  },
                  child: const Text('مسح'))),
        ]),
      ]);

  @override
  Widget build(BuildContext context) {
    final pages = [connTab(), remoteTab(), numsTab(), appsTab(), kbTab()];
    return Scaffold(
      appBar: AppBar(title: const Text('تليكومند سامسونج'), actions: [
        Padding(
            padding: const EdgeInsets.all(16),
            child: Icon(Icons.circle,
                size: 14, color: ok ? Colors.green : Colors.red)),
      ]),
      body: pages[tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.wifi), label: 'اتصال'),
          NavigationDestination(icon: Icon(Icons.gamepad), label: 'تحكم'),
          NavigationDestination(icon: Icon(Icons.dialpad), label: 'أرقام'),
          NavigationDestination(icon: Icon(Icons.apps), label: 'تطبيقات'),
          NavigationDestination(icon: Icon(Icons.keyboard), label: 'كتابة'),
        ],
      ),
    );
  }
}
