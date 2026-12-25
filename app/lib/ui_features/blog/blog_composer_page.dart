// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// XEP-0277 composer: new/edit post, or a comment on an existing post.

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mime/mime.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/blog/blog.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/blog/blog_media.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/untracker/image_metadata.dart';

class BlogComposerPage extends ConsumerStatefulWidget {
  const BlogComposerPage({
    super.key,
    required this.accountId,
    this.replyTo,
    this.editing,
  });

  final String accountId;
  final BlogPost? replyTo;
  final BlogPost? editing;

  @override
  ConsumerState<BlogComposerPage> createState() => _BlogComposerPageState();
}

class _BlogComposerPageState extends ConsumerState<BlogComposerPage> {
  final _title = TextEditingController();
  final _content = TextEditingController();
  final _link = TextEditingController();
  late String _accountId;

  Uint8List? _attachmentBytes;
  String? _attachmentName;
  String? _attachmentMime;
  String? _attachmentUrl;
  String? _attachmentType;

  String? _linkError;
  bool _busy = false;
  bool _uploading = false;

  bool get _comment => widget.replyTo != null;
  bool get _edit => widget.editing != null;

  @override
  void initState() {
    super.initState();
    _accountId = widget.accountId;
    final editing = widget.editing;
    if (editing != null) {
      _title.text = editing.title;
      _content.text = editing.content;
      _link.text = editing.linkUrl ?? '';
      _attachmentUrl = editing.attachmentUrl;
      _attachmentType = editing.attachmentType;
    }
    _link.addListener(_linkChanged);
  }

  void _linkChanged() {
    if (_linkError != null) setState(() => _linkError = null);
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _pickAttachment({required bool image}) async {
    if (_busy) return;
    final l10n = context.l10n;
    try {
      final file = await FilePicker.pickFile(
        type: image ? FileType.image : FileType.any,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.isEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.fileOpenFailed)));
        return;
      }
      final mime =
          lookupMimeType(file.name, headerBytes: bytes) ??
          (image ? 'image/jpeg' : 'application/octet-stream');
      setState(() {
        _attachmentBytes = bytes;
        _attachmentName = file.name;
        _attachmentMime = mime;
        _attachmentUrl = null;
        _attachmentType = mime;
      });
    } on PlatformException {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.fileOpenFailed)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.fileOpenFailed)));
    }
  }

  void _removeAttachment() {
    if (_busy) return;
    setState(() {
      _attachmentBytes = null;
      _attachmentName = null;
      _attachmentMime = null;
      _attachmentUrl = null;
      _attachmentType = null;
    });
  }

  bool _validLink(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.hasAuthority;
  }

  Future<void> _publish() async {
    if (_busy) return;
    final l10n = context.l10n;
    final commentText = _content.text.trim();
    final title = _title.text.trim();
    final content = commentText;
    final link = _link.text.trim();
    if (_comment) {
      if (commentText.isEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.postNeedsContent)));
        return;
      }
    } else {
      if (link.isNotEmpty && !_validLink(link)) {
        setState(() => _linkError = l10n.postLinkInvalid);
        return;
      }
      final hasAttachment =
          _attachmentBytes != null ||
          (_attachmentUrl?.trim().isNotEmpty ?? false);
      if (title.isEmpty && content.isEmpty && link.isEmpty && !hasAttachment) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.postNeedsContent)));
        return;
      }
    }

    final session = accountHub.session(_accountId);
    if (session is! XmppSession ||
        session.status != ConnectionStatus.connected) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.notConnectedTryAgain)));
      return;
    }
    final blog = session.blog;

    if (_comment) {
      setState(() => _busy = true);
      final ok = await blog.publishComment(widget.replyTo!, commentText);
      if (!mounted) return;
      if (ok) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.commentPublished)));
        DesktopWindows.finish(context, true);
      } else {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.errorPublishComment)));
      }
      return;
    }

    setState(() {
      _busy = true;
      _uploading = _attachmentBytes != null;
    });

    var attachmentUrl = _attachmentUrl;
    var attachmentType = _attachmentType;
    final bytes = _attachmentBytes;
    if (bytes != null) {
      try {
        final uploadBytes = (_attachmentMime ?? '').startsWith('image/')
            ? prepareImageBytesForSend(bytes)
            : bytes;
        final uploaded = await session.xmpp.httpFiles.uploadBytes(
          uploadBytes,
          fileName: _attachmentName ?? 'attachment',
          encrypt: false,
          mimeOverride: _attachmentMime,
        );
        attachmentUrl = uploaded.shareUrl;
        attachmentType = uploaded.mime;
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _uploading = false;
        });
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.uploadFailed('$e'))));
        return;
      }
    }
    if (mounted) setState(() => _uploading = false);

    final post = await blog.publishPost(
      existingId: widget.editing?.id,
      title: title,
      content: content,
      attachmentUrl: attachmentUrl,
      attachmentType: attachmentType,
      linkUrl: link.isEmpty ? null : link,
      published: widget.editing?.published,
    );
    if (!mounted) return;
    if (post != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.postPublished)));
      DesktopWindows.finish(context, true);
    } else {
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.errorPublishPost)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final inTask = DesktopWindows.isTaskRoot(context);
    final title = _comment
        ? l10n.addComment
        : (_edit ? l10n.editPost : l10n.newPost);
    final readyAccounts = accountsReadyForActions(protocol: ProtocolId.xmpp);
    final attachmentHasImage =
        (_attachmentBytes != null &&
            (_attachmentMime ?? '').startsWith('image/')) ||
        (_attachmentBytes == null &&
            _attachmentUrl != null &&
            ((_attachmentType ?? '').startsWith('image/') ||
                (_attachmentUrl!.toLowerCase().contains(
                  RegExp(r'\.(png|jpe?g|gif|webp|bmp|avif)(\?|$)'),
                ))));
    final attachmentLabel = _attachmentBytes != null
        ? (_attachmentName ?? l10n.file)
        : _attachmentUrl == null
        ? null
        : blogAttachmentName(
            _attachmentUrl!,
            _attachmentMime ?? _attachmentType,
          );

    Widget field({
      required TextEditingController controller,
      required String label,
      String? hint,
      String? errorText,
      int minLines = 1,
      int? maxLines = 1,
      TextInputType? keyboardType,
      ValueChanged<String>? onSubmitted,
    }) => TextField(
      controller: controller,
      enabled: !_busy,
      minLines: minLines,
      maxLines: maxLines,
      keyboardType: keyboardType,
      autocorrect: true,
      enableSuggestions: true,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        errorText: errorText,
        errorMaxLines: 2,
        alignLabelWithHint: minLines > 1,
      ),
      onSubmitted: onSubmitted,
    );

    final reply = widget.replyTo;
    final content = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (inTask) ...[
              Text(title, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 12),
            ],
            if (reply != null) ...[
              ExpressiveCard(
                color: scheme.surfaceContainerLow,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (reply.title.trim().isNotEmpty) ...[
                      Text(
                        reply.title,
                        style: theme.textTheme.titleMedium,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                    ],
                    if (reply.content.trim().isNotEmpty)
                      Text(
                        reply.content,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.35,
                        ),
                      )
                    else
                      Text(
                        reply.author,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              field(
                controller: _content,
                label: l10n.commentAction,
                minLines: 3,
                maxLines: null,
                keyboardType: TextInputType.multiline,
              ),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        l10n.postsNotE2eeWarning,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!_edit && readyAccounts.length > 1) ...[
                const SizedBox(height: 12),
                AccountActionPicker(
                  accounts: readyAccounts,
                  selectedId: _accountId,
                  enabled: !_busy,
                  onChanged: (id) => setState(() => _accountId = id),
                ),
              ] else
                const SizedBox(height: 16),
              field(
                controller: _title,
                label: l10n.postTitleLabel,
                maxLines: 2,
                keyboardType: TextInputType.text,
              ),
              const SizedBox(height: 12),
              field(
                controller: _content,
                label: l10n.postContentLabel,
                minLines: 5,
                maxLines: null,
                keyboardType: TextInputType.multiline,
              ),
              const SizedBox(height: 12),
              field(
                controller: _link,
                label: l10n.postLinkLabel,
                hint: 'https://example.com',
                errorText: _linkError,
                keyboardType: TextInputType.url,
              ),
              const SizedBox(height: 16),
              if (attachmentLabel != null) ...[
                if (attachmentHasImage)
                  _attachmentBytes != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.memory(
                            _attachmentBytes!,
                            height: 180,
                            width: double.infinity,
                            fit: BoxFit.cover,
                          ),
                        )
                      : BlogImage(accountId: _accountId, url: _attachmentUrl!)
                else
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.attach_file, color: scheme.onSurfaceVariant),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            attachmentLabel,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => unawaited(_pickAttachment(image: true)),
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: Text(l10n.attachImage),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => unawaited(_pickAttachment(image: false)),
                      icon: const Icon(Icons.attach_file, size: 18),
                      label: Text(l10n.attachFile),
                    ),
                    TextButton.icon(
                      onPressed: _busy ? null : _removeAttachment,
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: Text(l10n.removeAttachment),
                    ),
                  ],
                ),
              ] else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => unawaited(_pickAttachment(image: true)),
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: Text(l10n.attachImage),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => unawaited(_pickAttachment(image: false)),
                      icon: const Icon(Icons.attach_file, size: 18),
                      label: Text(l10n.attachFile),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: inTask ? null : AppBar(title: Text(title)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: content,
              ),
            ),
            Material(
              color: scheme.surface,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 600),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(50),
                          ),
                          onPressed: _busy ? null : () => unawaited(_publish()),
                          icon: _busy
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.send_outlined, size: 18),
                          label: Text(
                            _uploading
                                ? l10n.uploadingAttachment
                                : _busy && !_comment
                                ? l10n.publishing
                                : _busy
                                ? l10n.publishing
                                : _comment
                                ? l10n.commentAction
                                : l10n.publish,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
