import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/services/self_profile_session_guard.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/theme/app_colors.dart';

class UserAvatar extends StatelessWidget {
  final UserModel? user;
  final double size;
  final Color? backgroundColor;
  final VoidCallback? onTap;

  const UserAvatar({
    super.key,
    required this.user,
    this.size = 36,
    this.backgroundColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final initials = user?.initials ?? '?';
    final avatarUrl = user?.avatarUrl;

    final scope = CacheScope.fromCurrentUser();

    Widget buildAvatar(MemoryImage? local) {
      final ImageProvider<Object>? image = local ??
          (avatarUrl != null && avatarUrl.isNotEmpty ? NetworkImage(avatarUrl) : null);
      return CircleAvatar(
        key: ValueKey((user?.tenantId, user?.id)),
        radius: size / 2,
        backgroundColor: backgroundColor ?? AppColors.primary,
        foregroundImage: image,
        onForegroundImageError: image == null ? null : (_, _) {},
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            initials,
            style: TextStyle(
              color: Colors.white,
              fontSize: size * 0.35,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }

    final avatar = scope != null && user?.id == scope.userId &&
        user?.tenantId == scope.tenantId
        ? _PhotoListener(
            key: ValueKey(scope),
            scope: scope,
            builder: buildAvatar,
          )
        : buildAvatar(null);
    if (onTap == null) return avatar;

    return GestureDetector(onTap: onTap, child: avatar);
  }
}


/// Only the reduced PNG is persisted. The original file never leaves the device.
class ProfilePhoto {
  static final _revision = ValueNotifier<int>(0);
  static String key(CacheScope scope) =>
      'syntrace.photo.v1.${base64Url.encode(utf8.encode(jsonEncode([scope.tenantId, scope.userId])))}';

  // The header, profile and photo controls share one decode per session.
  static CacheScope? _owner;
  static Future<MemoryImage?>? _loading;

  static Future<MemoryImage?> read(CacheScope scope) {
    if (_owner != scope) {
      _owner = scope;
      _loading = null;
    }
    return _loading ??= _read(scope);
  }

  static void _invalidate() {
    _loading = null;
    _owner = null;
    _revision.value++;
  }

  static Future<MemoryImage?> _read(CacheScope scope) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = prefs.getString(key(scope));
      if (data == null || data.length > 900000) return null;
      return MemoryImage(base64Decode(data));
    } catch (_) {
      return null;
    }
  }

  static bool accepts(Uint8List bytes) {
    if (bytes.length < 12 || bytes.length > 5 * 1024 * 1024) return false;
    bool at(int start, List<int> signature) {
      for (var i = 0; i < signature.length; i++) {
        if (bytes[start + i] != signature[i]) return false;
      }
      return true;
    }
    return at(0, [255, 216, 255]) ||
        at(0, [137, 80, 78, 71, 13, 10, 26, 10]) ||
        (at(0, [82, 73, 70, 70]) && at(8, [87, 69, 66, 80]));
  }

  static Future<String> resize(Uint8List bytes) async {
    if (!accepts(bytes)) {
      throw const FormatException('Choose a JPG, PNG or WebP up to 5 MB.');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final w = descriptor.width;
      final h = descriptor.height;
      if (w < 1 || h < 1 || w * h > 24000000) {
        throw const FormatException('Choose a photo up to 24 megapixels.');
      }
      final longest = w > h ? w : h;
      final scale = longest > 256 ? 256 / longest : 1.0;
      codec = await descriptor.instantiateCodec(
        targetWidth: (w * scale).round().clamp(1, 256).toInt(),
        targetHeight: (h * scale).round().clamp(1, 256).toInt(),
      );
      image = (await codec.getNextFrame()).image;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null || png.lengthInBytes > 675000) {
        throw const FormatException('Choose a smaller photo.');
      }
      return base64Encode(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}

class _PhotoListener extends StatefulWidget {
  const _PhotoListener({super.key, required this.scope, required this.builder});
  final CacheScope scope;
  final Widget Function(MemoryImage?) builder;
  @override
  State<_PhotoListener> createState() => _PhotoListenerState();
}

class _PhotoListenerState extends State<_PhotoListener> {
  MemoryImage? _photo;

  @override
  void initState() {
    super.initState();
    ProfilePhoto._revision.addListener(_load);
    _load();
  }

  Future<void> _load() async {
    final revision = ProfilePhoto._revision.value;
    final photo = await ProfilePhoto.read(widget.scope);
    if (!mounted || !widget.scope.isCurrentSession ||
        revision != ProfilePhoto._revision.value) {
      return;
    }
    if (photo != _photo) setState(() => _photo = photo);
  }

  @override
  void dispose() {
    ProfilePhoto._revision.removeListener(_load);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_photo);
}

class ProfilePhotoActions extends StatefulWidget {
  const ProfilePhotoActions({super.key, required this.scope});
  final CacheScope scope;
  @override
  State<ProfilePhotoActions> createState() => _ProfilePhotoActionsState();
}

class _ProfilePhotoActionsState extends State<ProfilePhotoActions> {
  bool _busy = false;

  Future<void> _change({bool remove = false}) async {
    if (_busy || !widget.scope.isCurrentSession) return;
    setState(() => _busy = true);
    try {
      final guard = SelfProfileSessionGuard.capture(widget.scope);
      String? data;
      if (!remove) {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
          withData: true,
        );
        if (result == null || !mounted || !guard.isValid) return;
        final bytes = result.files.single.bytes;
        if (bytes == null) throw const FormatException('Cannot read this photo.');
        data = await ProfilePhoto.resize(bytes);
      }
      if (!mounted || !guard.isValid) return;
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || !guard.isValid) return;
      final key = ProfilePhoto.key(widget.scope);
      final saved = data == null
          ? await prefs.remove(key)
          : await prefs.setString(key, data);
      if (!saved) throw StateError('Could not save local profile photo.');
      ProfilePhoto._invalidate();
      if (!mounted || !guard.isValid) return;
      _notify(remove ? 'Local photo removed.' : 'Photo saved on this device.');
    } on FormatException {
      _notify('Choose a valid JPG, PNG or WebP up to 5 MB and 24 megapixels.');
    } catch (_) {
      _notify('Unable to update this photo. Check the image and device storage.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _notify(String message) {
    if (mounted && widget.scope.isCurrentSession) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => _PhotoListener(
    key: ValueKey(widget.scope),
    scope: widget.scope,
    builder: (photo) => Wrap(
      spacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _change(),
          icon: const Icon(Icons.add_a_photo_outlined, size: 18),
          label: Text(photo == null ? 'Add photo' : 'Change photo'),
        ),
        if (photo != null)
          IconButton(
            tooltip: 'Remove local photo',
            onPressed: _busy ? null : () => _change(remove: true),
            icon: const Icon(Icons.delete_outline),
          ),
        Text('This device only', style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );
}
