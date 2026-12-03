 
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
  final macCtl = TextEditingController();
  final txt = TextEditingController();
  WebSocket? ws;
  String status = 'غير متصل';
  String info = '';
  bool ok = false, scanning = false;
  String? token;
  SharedPreferences? p;
  int tab = 0;
  List<String> found = [];
  Map<String, String> installed = {};

  static const btnBg = Color(0xFF2A3345);

  static const apps = {
    'YouTube': ['youtube', '111299001912'],
    'Netflix': ['netflix', '3201907018807', '11101200001'],
    'Prime Video': ['prime', '3201910019365', '3201512006785'],
    'Disney+': ['disney', '3201901017640'],
    'Spotify': ['spotify', '3201606009684'],
    'المتصفح': ['internet', 'org.tizen.browser'],
  };

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((x) {
      p = x;
      ip.text = x.getString('ip') ?? '';
      macCtl.text = x.getString('mac') ?? '';
      token = x.getString('token');
      setState(() {});
      if (ip.text.isNotEmpty) connect();
    });
  }

  void snack(String t) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
    }
  }

  Future<void> loadInfo(String host) async {
    try {
      final c = HttpClient()..connectionTimeout = const Duration(seconds: 4);
      final r = await (await c.getUrl(Uri.parse('http://$host:8001/api/v2/')))
          .close();
      final body = await utf8.decodeStream(r);
      c.close();
      final d = jsonDecode(body)['device'];
      if (mounted) {
        setState(() {
          info = '${d['modelName'] ?? ''}  •  ${d['name'] ?? ''}';
          final m = d['wifiMac'];
          if (m != null && macCtl.text.trim().isEmpty) {
            macCtl.text = m.toString();
            p?.setString('mac', macCtl.text);
          }
        });
      }
    } catch (_) {}
  }

  void askApps() => send({
        'method': 'ms.channel.emit',
        'params': {'data': '', 'event': 'ed.installedApp.get', 'to': 'host'}
      });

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
            loadInfo(host);
            askApps();
          } else if (j['event'] == 'ed.installedApp.get') {
            final d = j['data'];
            final l = d is Map ? d['data'] : d;
            if (l is List) {
              setState(() {
                for (final a in l) {
                  if (a is Map && a['appId'] != null) {
                    installed[(a['name'] ?? a['appId']).toString()] =
                        a['appId'].toString();
                  }
                }
              });
            }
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

  Future<void> wake() async {
    HapticFeedback.mediumImpact();
    final m = macCtl.text.trim();
    List<int> b;
    try {
      b = m.split(RegExp('[:-]')).map((x) => int.parse(x, radix: 16)).toList();
      if (b.length != 6) throw 'bad';
    } catch (_) {
      snack('عنوان MAC غير صحيح. اتصل بالتلفاز وهو مشغّل مرة واحدة ليُحفظ');
      return;
    }
    p?.setString('mac', m);
    final pkt = <int>[...List.filled(6, 255), for (var i = 0; i < 16; i++) ...b];
    final host = ip.text.trim();
    final targets = ['255.255.255.255'];
    if (host.contains('.')) {
      targets.add('${host.substring(0, host.lastIndexOf('.'))}.255');
    }
    try {
      final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      s.broadcastEnabled = true;
      for (final t in targets) {
        for (final port in [9, 7]) {
          s.send(pkt, InternetAddress(t), port);
        }
      }
      await Future.delayed(const Duration(milliseconds: 200));
      s.close();
    } catch (e) {
      snack('تعذر إرسال أمر التشغيل');
      return;
    }
    snack('تم إرسال أمر التشغيل، انتظر قليلاً...');
    for (var i = 0; i < 6 && !ok; i++) {
      await Future.delayed(const Duration(seconds: 5));
      if (!mounted || ok) break;
      await connect();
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

  void emitLaunch(String id, String type) => send({
        'method': 'ms.channel.emit',
        'params': {
          'event': 'ed.apps.launch',
          'to': 'host',
          'data': {'action_type': type, 'appId': id}
        }
      });

  List<String> idsFor(String key, List<String> fallback) {
    final r = <String>[];
    installed.forEach((n, id) {
      if (n.toLowerCase().contains(key)) r.add(id);
    });
    return [...r, ...fallback.where((x) => !r.contains(x))];
  }

  Future<void> openApp(List<String> ids) async {
    HapticFeedback.lightImpact();
    String res = 'لم يتم الإرسال';
    final host = ip.text.trim();
    for (final id in ids) {
      emitLaunch(id, 'DEEP_LINK');
      try {
        final c = HttpClient()..connectionTimeout = const Duration(seconds: 4);
        final r = await (await c
                .postUrl(Uri.parse('http://$host:8001/api/v2/applications/$id')))
            .close();
        await r.drain();
        c.close();
        res = 'HTTP ${r.statusCode}';
        if (r.statusCode == 200) break;
        emitLaunch(id, 'NATIVE_LAUNCH');
      } catch (e) {
        res = 'تعذر الإرسال عبر REST';
      }
    }
    snack('$res  •  تطبيقات مكتشفة: ${installed.length}');
  }

  void typeText(String s) => send({
        'method': 'ms.remote.control',
        'params': {
          'Cmd': base64Encode(utf8.encode(s)),
          'DataOfCmd': 'base64',
          'TypeOfRemote': 'SendInputString'
        }
      });

  Widget btn(VoidCallback f, {IconData? i, String? t, Color? c, double w = 76}) =>
      Padding(
        padding: const EdgeInsets.all(5),
        child: SizedBox(
          width: w,
          height: 56,
          child: FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: c ?? btnBg,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16))),
            onPressed: f,
            child: i != null
                ? Icon(i, size: 26, color: Colors.white)
                : Text(t!,
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.white)),
          ),
        ),
      );

  Widget kb(String k, {IconData? i, String? t, Color? c, double w = 76}) =>
      btn(() => press(k), i: i, t: t, c: c, w: w);

  Widget row(List<Widget> w) =>
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: w);

  Widget connTab() => ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
            controller: ip,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
                labelText: 'عنوان IP للتلفاز',
                hintText: '192.168.1.20',
                border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            controller: macCtl,
            onChanged: (v) => p?.setString('mac', v),
            decoration: const InputDecoration(
                labelText: 'عنوان MAC (لتشغيل التلفاز)',
                hintText: 'AA:BB:CC:DD:EE:FF',
                border: OutlineInputBorder())),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: FilledButton(
                  onPressed: connect, child: const Text('اتصال'))),
          const SizedBox(width: 8),
          Expanded(
              child: FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: btnBg, foregroundColor: Colors.white),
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
        if (info.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Center(child: Text(info, textAlign: TextAlign.center))),
      ]);

  Widget remoteTab() => ListView(padding: const EdgeInsets.all(12), children: [
        row([
          btn(wake, t: 'تشغيل', c: Colors.green.shade700),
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

  Widget appsTab() => ListView(padding: const EdgeInsets.all(12), children: [
        Wrap(spacing: 10, runSpacing: 10, children: [
          for (final e in apps.entries)
            SizedBox(
              width: 160,
              height: 56,
              child: FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: btnBg,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16))),
                  onPressed: () =>
                      openApp(idsFor(e.value.first, e.value.sublist(1))),
                  child: Text(e.key,
                      style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: Colors.white))),
            ),
        ]),
        const SizedBox(height: 12),
        ListTile(
            leading: const Icon(Icons.refresh),
            title: Text('كل تطبيقات التلفاز (${installed.length})'),
            subtitle: const Text('اضغط لتحديث القائمة'),
            onTap: askApps),
        for (final e in installed.entries)
          ListTile(
              dense: true,
              leading: const Icon(Icons.play_circle_outline),
              title: Text(e.key),
              onTap: () => openApp([e.value])),
      ]);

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
              child: FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: btnBg, foregroundColor: Colors.white),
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