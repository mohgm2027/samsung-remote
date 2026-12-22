import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';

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
  final stt = SpeechToText();
  WebSocket? ws;
  Timer? rep;
  String status = 'غير متصل';
  String info = '';
  String voiceLang = 'ar_SA';
  bool ok = false, scanning = false, listening = false, sttReady = false;
  bool autoListen = false;
  String? token;
  SharedPreferences? p;
  int tab = 0;
  int _last = 0;
  double mx = 0, my = 0;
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

  static const voiceApps = {
    'youtube': ['youtube', 'يوتيوب', 'يوتوب'],
    'netflix': ['netflix', 'نتفليكس', 'نيتفليكس'],
    'prime': ['prime', 'برايم'],
    'disney': ['disney', 'ديزني'],
    'spotify': ['spotify', 'سبوتيفاي'],
    'internet': ['متصفح', 'browser', 'navigateur'],
  };

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((x) {
      p = x;
      ip.text = x.getString('ip') ?? '';
      macCtl.text = x.getString('mac') ?? '';
      voiceLang = x.getString('lang') ?? 'ar_SA';
      autoListen = x.getBool('auto') ?? false;
      token = x.getString('token');
      setState(() {});
      if (ip.text.isNotEmpty) connect();
      if (autoListen) Future.delayed(const Duration(seconds: 1), listen);
    });
  }

  @override
  void dispose() {
    rep?.cancel();
    stt.stop();
    super.dispose();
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

  void move(double dx, double dy) {
    mx += dx * 2;
    my += dy * 2;
    final n = DateTime.now().millisecondsSinceEpoch;
    if (n - _last < 40) return;
    _last = n;
    send({
      'method': 'ms.remote.control',
      'params': {
        'Cmd': 'Move',
        'Position': {'x': mx.round(), 'y': my.round(), 'Time': '0'},
        'TypeOfRemote': 'ProcessMouseDevice'
      }
    });
    mx = 0;
    my = 0;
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

  // ---------- الأوامر الصوتية ----------
  String norm(String s) {
    const ar = '٠١٢٣٤٥٦٧٨٩';
    var r = s.toLowerCase();
    for (var i = 0; i < 10; i++) {
      r = r.replaceAll(ar[i], '$i');
    }
    return r;
  }

  bool has(String s, List<String> w) => w.any(s.contains);

  Future<String> handleVoice(String raw) async {
    final s = norm(raw);
    final n = int.tryParse(RegExp(r'\d+').firstMatch(s)?.group(0) ?? '');
    for (final e in voiceApps.entries) {
      if (has(s, e.value)) {
        final a = apps.values.firstWhere((v) => v.first == e.key);
        openApp(idsFor(a.first, a.sublist(1)));
        return 'فتح ${e.value.first}';
      }
    }
    if (has(s, ['كتم', 'mute', 'muet', 'صامت'])) {
      press('KEY_MUTE');
      return 'كتم الصوت';
    }
    if (has(s, ['صوت', 'volume', 'son'])) {
      final up = has(s, ['ارفع', 'زد', 'زيد', 'volume up', 'monte', 'plus']);
      final down = has(s, ['اخفض', 'خفض', 'انقص', 'نقص', 'baisse', 'moins', 'down']);
      if (up || down) {
        for (var i = 0; i < (n ?? 1).clamp(1, 20); i++) {
          press(up ? 'KEY_VOLUP' : 'KEY_VOLDOWN');
          await Future.delayed(const Duration(milliseconds: 150));
        }
        return up ? 'رفع الصوت' : 'خفض الصوت';
      }
    }
    if (has(s, ['قناة', 'القناة', 'channel', 'chaine', 'chaîne'])) {
      if (n != null) {
        for (final d in n.toString().split('')) {
          press('KEY_$d');
          await Future.delayed(const Duration(milliseconds: 250));
        }
        press('KEY_ENTER');
        return 'القناة $n';
      }
      if (has(s, ['التالية', 'next', 'suivante'])) {
        press('KEY_CHUP');
        return 'القناة التالية';
      }
      if (has(s, ['السابقة', 'previous', 'précédente'])) {
        press('KEY_CHDOWN');
        return 'القناة السابقة';
      }
    }
    if (has(s, ['شغل التلفاز', 'شغل التلفزيون', 'اشعل', 'allume', 'turn on'])) {
      wake();
      return 'تشغيل التلفاز';
    }
    if (has(s, ['اطفئ', 'أطفئ', 'اطفي', 'أطفي', 'اغلق', 'أغلق', 'éteins', 'eteins', 'turn off', 'power off'])) {
      press('KEY_POWER');
      return 'إطفاء التلفاز';
    }
    final keys = {
      'KEY_HOME': ['الرئيسية', 'home', 'accueil'],
      'KEY_RETURN': ['رجوع', 'ارجع', 'back', 'retour'],
      'KEY_ENTER': ['موافق', 'تأكيد', 'okay', 'ok', 'valide'],
      'KEY_UP': ['فوق', 'haut', 'up'],
      'KEY_DOWN': ['تحت', 'bas', 'down'],
      'KEY_LEFT': ['يسار', 'gauche', 'left'],
      'KEY_RIGHT': ['يمين', 'droite', 'right'],
    };
    for (final e in keys.entries) {
      if (has(s, e.value)) {
        press(e.key);
        return e.value.first;
      }
    }
    return 'لم أفهم: $raw';
  }

  Future<void> listen() async {
    if (listening) {
      await stt.stop();
      if (mounted) setState(() => listening = false);
      return;
    }
    if (!sttReady) {
      sttReady = await stt.initialize(onStatus: (s) {
        if ((s == 'done' || s == 'notListening') && mounted) {
          setState(() => listening = false);
        }
      }, onError: (e) {
        if (mounted) setState(() => listening = false);
      });
    }
    if (!sttReady) {
      snack('الميكروفون غير متاح، فعّل إذن الميكروفون للتطبيق');
      return;
    }
    setState(() => listening = true);
    var done = false;
    await stt.listen(
        localeId: voiceLang,
        onResult: (r) async {
          if (r.finalResult && !done) {
            done = true;
            snack(await handleVoice(r.recognizedWords));
          }
        });
  }

  // ---------- الواجهة ----------
  Widget btn(VoidCallback f,
      {IconData? i, String? t, Color? c, double w = 70, String? rk}) {
    final b = Padding(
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
    if (rk == null) return b;
    return GestureDetector(
        onLongPressStart: (_) {
          rep?.cancel();
          rep = Timer.periodic(
              const Duration(milliseconds: 170), (_) => press(rk));
        },
        onLongPressEnd: (_) => rep?.cancel(),
        onLongPressCancel: () => rep?.cancel(),
        child: b);
  }

  Widget kb(String k,
          {IconData? i, String? t, Color? c, double w = 70, bool r = false}) =>
      btn(() => press(k), i: i, t: t, c: c, w: w, rk: r ? k : null);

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
        const SizedBox(height: 8),
        Center(child: Text(status)),
        if (info.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Center(child: Text(info, textAlign: TextAlign.center))),
        const Divider(height: 32),
        Row(children: [
          const Text('لغة الأوامر الصوتية:  '),
          DropdownButton<String>(
              value: voiceLang,
              items: const [
                DropdownMenuItem(value: 'ar_SA', child: Text('العربية')),
                DropdownMenuItem(value: 'fr_FR', child: Text('Français')),
                DropdownMenuItem(value: 'en_US', child: Text('English')),
              ],
              onChanged: (v) {
                setState(() => voiceLang = v!);
                p?.setString('lang', v!);
              }),
        ]),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('الاستماع تلقائياً عند فتح التطبيق'),
            value: autoListen,
            onChanged: (v) {
              setState(() => autoListen = v);
              p?.setBool('auto', v);
            }),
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
          kb('KEY_UP', i: Icons.keyboard_arrow_up, r: true),
          Row(mainAxisSize: MainAxisSize.min, children: [
            kb('KEY_LEFT', i: Icons.keyboard_arrow_left, r: true),
            kb('KEY_ENTER', t: 'OK', c: const Color(0xFF1E88E5)),
            kb('KEY_RIGHT', i: Icons.keyboard_arrow_right, r: true),
          ]),
          kb('KEY_DOWN', i: Icons.keyboard_arrow_down, r: true),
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
            kb('KEY_VOLUP', i: Icons.add, r: true),
            kb('KEY_VOLDOWN', i: Icons.remove, r: true),
          ]),
          Column(children: [
            const Text('القنوات'),
            kb('KEY_CHUP', i: Icons.add, r: true),
            kb('KEY_CHDOWN', i: Icons.remove, r: true),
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
        const Divider(height: 28),
        row([
          kb('KEY_RED', t: '●', c: Colors.red.shade700),
          kb('KEY_GREEN', t: '●', c: Colors.green.shade700),
          kb('KEY_YELLOW', t: '●', c: Colors.amber.shade700),
          kb('KEY_CYAN', t: '●', c: Colors.blue.shade700),
        ]),
        row([
          kb('KEY_REWIND', i: Icons.fast_rewind),
          kb('KEY_PLAY', i: Icons.play_arrow),
          kb('KEY_PAUSE', i: Icons.pause),
          kb('KEY_FF', i: Icons.fast_forward),
        ]),
        row([kb('KEY_STOP', i: Icons.stop)]),
      ]);

  Widget padTab() => Column(children: [
        Expanded(
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: GestureDetector(
                    onPanUpdate: (d) => move(d.delta.dx, d.delta.dy),
                    onTap: () => press('KEY_ENTER'),
                    child: Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                            color: const Color(0xFF1C2330),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: Colors.white24)),
                        child: const Center(
                            child: Text('حرّك إصبعك هنا\nاضغط للنقر',
                                textAlign: TextAlign.center)))))),
        row([
          kb('KEY_RETURN', i: Icons.arrow_back),
          kb('KEY_HOME', i: Icons.home),
          kb('KEY_ENTER', t: 'OK'),
        ]),
        const SizedBox(height: 8),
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
    final pages = [
      connTab(),
      remoteTab(),
      numsTab(),
      padTab(),
      appsTab(),
      kbTab()
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('تليكومند سامسونج'), actions: [
        IconButton(
            tooltip: 'أوامر صوتية',
            icon: Icon(listening ? Icons.mic : Icons.mic_none,
                color: listening ? Colors.red : null),
            onPressed: listen),
        Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 16, 16),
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
          NavigationDestination(icon: Icon(Icons.touch_app), label: 'لمس'),
          NavigationDestination(icon: Icon(Icons.apps), label: 'تطبيقات'),
          NavigationDestination(icon: Icon(Icons.keyboard), label: 'كتابة'),
        ],
      ),
    );
  }
}
