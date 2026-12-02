import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const MaterialApp(
    home: Remote(), debugShowCheckedModeBanner: false));

class Remote extends StatefulWidget {
  const Remote({super.key});
  @override
  State<Remote> createState() => _RemoteState();
}

class _RemoteState extends State<Remote> {
  final ip = TextEditingController();
  WebSocket? ws;
  String status = 'غير متصل';
  String? token;
  SharedPreferences? p;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((x) {
      p = x;
      ip.text = x.getString('ip') ?? '';
      token = x.getString('token');
      setState(() {});
    });
  }

  Future<void> connect() async {
    ws?.close();
    final host = ip.text.trim();
    p?.setString('ip', host);
    setState(() => status = 'جاري الاتصال... وافق على الطلب في التلفاز');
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
            setState(() => status = 'متصل ✓');
          }
        } catch (_) {}
      }, onDone: () {
        if (mounted) setState(() => status = 'انقطع الاتصال');
      });
    } catch (e) {
      setState(() => status = 'فشل الاتصال، تأكد من العنوان والشبكة');
    }
  }

  void key(String k) => ws?.add(jsonEncode({
        'method': 'ms.remote.control',
        'params': {
          'Cmd': 'Click',
          'DataOfCmd': k,
          'Option': 'false',
          'TypeOfRemote': 'SendRemoteKey'
        }
      }));

  Widget b(String label, String k, {Color? c}) => Padding(
        padding: const EdgeInsets.all(4),
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: c, minimumSize: const Size(72, 52)),
          onPressed: () => key(k),
          child: Text(label, textAlign: TextAlign.center),
        ),
      );

  Widget row(List<Widget> w) =>
      Row(mainAxisAlignment: MainAxisAlignment.center, children: w);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('تليكومند سامسونج')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Row(children: [
          Expanded(
              child: TextField(
                  controller: ip,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'عنوان IP للتلفاز', hintText: '192.168.1.20'))),
          const SizedBox(width: 8),
          ElevatedButton(onPressed: connect, child: const Text('اتصال')),
        ]),
        Padding(
            padding: const EdgeInsets.all(8),
            child: Text(status, textAlign: TextAlign.center)),
        row([
          b('⏻', 'KEY_POWER', c: Colors.red.shade300),
          b('مصدر', 'KEY_SOURCE'),
          b('🔇', 'KEY_MUTE'),
        ]),
        row([b('▲', 'KEY_UP')]),
        row([b('◀', 'KEY_LEFT'), b('OK', 'KEY_ENTER'), b('▶', 'KEY_RIGHT')]),
        row([b('▼', 'KEY_DOWN')]),
        row([b('رجوع', 'KEY_RETURN'), b('Home', 'KEY_HOME'), b('قائمة', 'KEY_MENU')]),
        const SizedBox(height: 12),
        row([
          Column(children: [
            b('Vol +', 'KEY_VOLUP'),
            b('Vol -', 'KEY_VOLDOWN'),
          ]),
          const SizedBox(width: 40),
          Column(children: [
            b('CH +', 'KEY_CHUP'),
            b('CH -', 'KEY_CHDOWN'),
          ]),
        ]),
      ]),
    );
  }
}
