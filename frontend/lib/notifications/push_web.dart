import 'dart:convert';
import 'dart:js_interop';

@JS('kgPush')
external JSPromise<JSString> _invoke(JSString action, JSString key, JSString user);

Future<Map<String, dynamic>> devicePush(String action,
    [String key = '', String user = '']) async {
  final result = await _invoke(action.toJS, key.toJS, user.toJS).toDart;
  return jsonDecode(result.toDart) as Map<String, dynamic>;
}
