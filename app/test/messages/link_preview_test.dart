// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/xmpp/media/link_preview.dart';

/// A fetcher that records what it was asked for and never touches a network.
class RecordingFetcher implements LinkPreviewFetcher {
  RecordingFetcher({this.fail = false});
  final bool fail;
  final List<String> asked = <String>[];

  @override
  Future<LinkPreview> fetch(PreviewAllowed approved) async {
    asked.add(approved.url);
    if (fail) throw Exception('offline');
    return mergePreview(
      detectedUrl: approved.url,
      announced: OutOfBandData.tryParse(url: approved.url, title: 'Fetched'),
    )!;
  }
}

/// The plain case: an unblocked sender, previews on, a readable message.
const plainContext = PreviewContext(sender: 'peer@example.org');

/// Previews switched on, which is not the default and is named everywhere so
/// that no test accidentally passes because nothing was fetched.
const onPolicy = LinkPreviewPolicy(previewsEnabled: true);

void main() {
  const url = 'https://example.com/a';
  final card = OutOfBandData.tryParse(
    url: url,
    title: 'Title',
    description: 'Original description',
  )!;

  test('refusals suppress both inline display and network access', () async {
    const blocked = PreviewContext(sender: 'peer', blocked: true);
    const unread = PreviewContext(sender: 'peer', undecryptable: true);
    const off = LinkPreviewPolicy();
    for (final (policy, context, reason) in [
      (onPolicy, blocked, PreviewRefusal.senderBlocked),
      (off, blocked, PreviewRefusal.senderBlocked),
      (onPolicy, unread, PreviewRefusal.unreadableMessage),
      (off, plainContext, PreviewRefusal.previewsDisabled),
      for (final sender in ['', '  '])
        (
          onPolicy,
          PreviewContext(sender: sender),
          PreviewRefusal.unknownSender,
        ),
    ]) {
      final preview = mergePreview(detectedUrl: url, announced: card)!;
      final verdict = policy.mayFetchPreview(
        context: context,
        preview: preview,
      ) as PreviewRefused;
      expect(verdict.reason, reason);
      expect(
        policy.display(context: context, preview: preview),
        PreviewDisplay.none,
        reason: '$reason',
      );
      final fetcher = RecordingFetcher();
      expect(
        await loadPreview(
          policy: policy,
          fetcher: fetcher,
          body: url,
          context: context,
          announced: card,
        ),
        isNull,
      );
      expect(fetcher.asked, isEmpty, reason: '$reason');
    }
    for (final reason in PreviewRefusal.values) {
      expect(reason.title, isNotEmpty);
      expect(reason.consequence, isNotEmpty);
    }
  });

  test(
    'fetch the first approved link once, retaining sender metadata',
    () async {
      final fetcher = RecordingFetcher();
      final loaded = await loadPreview(
        policy: onPolicy,
        fetcher: fetcher,
        body: 'see $url and https://example.org/b',
        announced: card,
        context: plainContext,
      );
      expect(fetcher.asked, [url]);
      expect(loaded!.url, url);
      expect(loaded.title, 'Fetched');
      expect(loaded.description, 'Original description');
      expect(loaded.urlFromStanza, isFalse);
      expect(loaded.announcedUrl, isNull);
    },
  );

  test('a failed fetch yields no preview', () async {
    final fetcher = RecordingFetcher(fail: true);
    expect(
      await loadPreview(
        policy: onPolicy,
        fetcher: fetcher,
        body: url,
        context: plainContext,
        announced: card,
      ),
      isNull,
    );
    expect(fetcher.asked, [url]);
  });

  test('a different advertised URL cannot supply the body link title', () {
    const actual = 'https://example.org/real';
    final preview = mergePreview(detectedUrl: actual, announced: card)!;
    expect(preview.announcedUrl, url);
    expect(preview.url, actual);
    expect(preview.title, isNull);
    expect(preview.hasSomethingToShow, isFalse);
    expect(
      onPolicy.display(context: plainContext, preview: preview),
      PreviewDisplay.onDemand,
    );
    final approved = onPolicy.mayFetchPreview(
      context: plainContext,
      preview: preview,
    ) as PreviewAllowed;
    expect(approved.url, actual);
  });

  test('only an out-of-band element supplies a URL when the body has none', () {
    expect(previewForBody('no links here'), isNull);
    final preview = mergePreview(detectedUrl: null, announced: card)!;
    expect(preview.urlFromStanza, isTrue);
    expect(preview.url, url);
  });

  test('scanner distinguishes URL identity from the original spelling', () {
    expect(scanUrls('HTTPS://EXAMPLE.COM/a#one $url $url').links, [
      'HTTPS://EXAMPLE.COM/a#one',
    ]);
    expect(scanUrls('$url https://example.com/A').links, hasLength(2));
    expect(scanUrls('(see $url).').links, [url]);
    expect(scanUrls('$url(bar) is good').links, ['$url(bar)']);
    for (final body in [
      '',
      '  ',
      'x$url .$url',
      'www.example.com',
      'xmpp:peer@example.org and file:///x',
    ]) {
      expect(scanUrls(body).links, isEmpty, reason: body);
    }
  });

  test(
    'quoted URLs are listed separately and do not hide an unquoted copy',
    () {
      final quoted = scanUrls('>>> $url\n\nlook at it');
      expect(quoted.links, isEmpty);
      expect(quoted.insideQuote, [url]);
      expect(quoted.distinctFound, 1);
      final mixed = scanUrls('> $url\n$url https://example.org/b');
      expect(mixed.links, [url, 'https://example.org/b']);
      expect(mixed.insideQuote, [url]);
    },
  );

  test('cutting a title at the limit preserves complete characters', () {
    final prefix = 'a' * (kMaxPreviewTitleChars - 2);
    final data = OutOfBandData.tryParse(url: url, title: '$prefix😀!');
    expect(
      mergePreview(detectedUrl: url, announced: data)!.displayTitle,
      '$prefix…',
    );
  });

  group('a link inside code', () {
    test('an inline code span is not shared, only offered', () {
      // A URL in backticks is text that *mentions* an address: a sample
      // endpoint, a log line, a signature. A card under it says "this is what they
      // are sharing", and they were not sharing that.
      final scan = scanUrls('try `curl https://api.example.com/v1` first');
      expect(scan.links, isEmpty);
      expect(scan.insideCode, ['https://api.example.com/v1']);
    });

    test('a fenced block is code throughout', () {
      final scan = scanUrls(
        '```\nhttps://example.com/a\nhttps://example.com/b\n```',
      );
      expect(scan.links, isEmpty);
      expect(scan.insideCode, [
        'https://example.com/a',
        'https://example.com/b',
      ]);
    });

    test('a link after the fence is the message\'s own', () {
      final scan = scanUrls(
        '```\nhttps://example.com/a\n```\nhttps://b.example/c',
      );
      expect(scan.links, ['https://b.example/c']);
    });

    test('an unmatched backtick swallows the rest of the line', () {
      // Wrong in the other direction this costs one stray character, and the cost
      // there is a request to a host nobody chose. Right this way it costs a
      // missing preview, which is recoverable.
      final scan = scanUrls('oops ` https://example.com/a');
      expect(scan.links, isEmpty);
      expect(scan.insideCode, ['https://example.com/a']);
    });

    test('code links do not spend the budget of real ones', () {
      // The cap bounds automatic fetching, and a code link is only ever fetched
      // after a tap. If they shared a budget, three sample URLs in a fence would
      // cost the message its real preview — a strange thing to have done to
      // somebody for free.
      final body = [
        '`https://a.example/1`',
        '`https://a.example/2`',
        '`https://a.example/3`',
        'https://real.example/x',
      ].join('\n');
      final scan = scanUrls(body);
      expect(scan.links, ['https://real.example/x']);
      expect(scan.insideCode.length, 3);
    });
  });

  group('the cap', () {
    String manyLinks(int n) =>
        List.generate(n, (i) => 'https://example.com/$i').join(' ');

    test('only distinct links consume slots and the first three win', () {
      final capped = scanUrls(manyLinks(5));
      expect(capped.links, manyLinks(3).split(' '));
      expect(capped.distinctFound, 5);
      expect(capped.droppedForCap, isTrue);
      final repeated = scanUrls('${manyLinks(3)} ${manyLinks(3)}');
      expect(repeated.links, hasLength(kMaxPreviewUrls));
      expect(repeated.droppedForCap, isFalse);
    });
  });

  group('addresses this client will not fetch', () {
    test('the loopback interface, from a one-line message', () {
      // The worst thing that happens if this rule is missing: a stranger's
      // message reaches a service on the phone's own loopback.
      expect(scanUrls('http://127.0.0.1:8080/admin').links, isEmpty);
      expect(scanUrls('http://[::1]:9000/x').links, isEmpty);
      expect(scanUrls('http://localhost/x').links, isEmpty);
    });

    test('the router, and the rest of the local network', () {
      expect(scanUrls('http://192.168.1.1/').links, isEmpty);
      expect(scanUrls('http://10.0.0.5/').links, isEmpty);
      expect(scanUrls('http://172.16.4.4/').links, isEmpty);
    });

    test('the cloud metadata endpoint', () {
      // 169.254.169.254 hands out credentials to anything that asks, which is
      // the whole reason it is worth naming in a test.
      expect(
        scanUrls('http://169.254.169.254/latest/meta-data/').links,
        isEmpty,
      );
    });

    test('a hostname is not refused for being a name', () {
      // The refusal list is not the SSRF defence and must not be mistaken for it:
      // nothing here knows what a name resolves to. The fetcher has to check the
      // address it connected to, and a rule that refused all names would just be
      // a rule that breaks every link preview.
      expect(scanUrls('https://example.com/').links, ['https://example.com/']);
      expect(scanUrls('https://a.example.org/x?y=1#z').links, isNotEmpty);
    });

    test('userinfo, where the text and the address disagree quietly', () {
      // `https://archive.example@tracker.example` reads as archive.example to
      // anybody skimming it, and the request goes to tracker.example. Stripping
      // the userinfo would leave a URL we fetched that is not the one written.
      expect(
        scanUrls('https://archive.example@tracker.example/').links,
        isEmpty,
      );
    });

    test('an address longer than the limit is refused, not shortened', () {
      final long = 'https://example.com/${'a' * (kMaxUrlLength + 10)}';
      expect(scanUrls(long).links, isEmpty);
    });

    test('an element naming a private address is refused outright', () {
      expect(OutOfBandData.tryParse(url: 'http://192.168.0.1/'), isNull);
    });

    test('an empty or whitespace address is not an address', () {
      expect(OutOfBandData.tryParse(url: ''), isNull);
      expect(OutOfBandData.tryParse(url: '   '), isNull);
      expect(OutOfBandData.tryParse(url: null), isNull);
    });
  });

  group('adversarial input', () {
    test('percent signs are not a URL and do not blow up the scan', () {
      // `%%%` is not an address, and the first version of this scanner used a
      // pattern with a repetition that made a line of them take exponential time.
      final scan = scanUrls('%%% https://example.com/%%%');
      expect(scan.links, ['https://example.com/%%%']);
    });

    test('a long run of brackets is punctuation, not a hang', () {
      final body = 'https://example.com/a${')' * 5000}';
      final scan = scanUrls(body);
      expect(scan.links, ['https://example.com/a']);
    });

    test('a line of angle brackets is just a line', () {
      final scan = scanUrls('<' * 5000);
      expect(scan.links, isEmpty);
      expect(scan.distinctFound, 0);
    });

    test('a huge body does not produce a huge request count', () {
      // The cap is a bound on what one message can make the device do, so a body
      // full of links must not be a body full of fetches.
      final body = List.generate(
        2000,
        (i) => 'https://example.com/$i',
      ).join('\n');
      final scan = scanUrls(body);
      expect(scan.links.length, kMaxPreviewUrls);
      expect(scan.distinctFound, 2000);
      expect(scan.droppedForCap, isTrue);
    });

    test('a body that is only a scheme is not a URL', () {
      expect(scanUrls('https://').links, isEmpty);
      expect(scanUrls('http://').links, isEmpty);
    });

    test('a data: URI in the body is not a preview', () {
      expect(scanUrls('data:image/png;base64,AAAA').links, isEmpty);
    });

    test('an enormous title does not reach the card', () {
      final preview = mergePreview(
        detectedUrl: 'https://example.com/a',
        announced: OutOfBandData.tryParse(
          url: 'https://example.com/a',
          title: 'x' * (kMaxTitleLength + 1),
        ),
      )!;
      expect(preview.title, isNull);
      expect(preview.displayTitle, isEmpty);
    });

    test('a huge description that survives is still cut for drawing', () {
      // What we keep and what we draw are different decisions. If they were one,
      // a hostile sender would decide how much memory the bubble spends.
      final preview = mergePreview(
        detectedUrl: 'https://example.com/a',
        announced: OutOfBandData.tryParse(
          url: 'https://example.com/a',
          description: 'y' * (kMaxDescriptionLength - 1),
        ),
      )!;
      expect(preview.description!.length, kMaxDescriptionLength - 1);
      expect(
        preview.displayDescription.length,
        lessThanOrEqualTo(kMaxPreviewDescriptionChars),
      );
    });

    test('a negative size claim does not become a small one', () {
      final data = OutOfBandData.tryParse(
        url: 'https://example.com/a',
        size: -1,
      )!;
      expect(data.size, isNull);
    });

    test('a broken data URI yields no bytes rather than an exception', () {
      expect(
        thumbnailBytes(
          const OutOfBandThumbnail(uri: 'data:image/png;base64,%%%'),
        ),
        isNull,
      );
      expect(thumbnailBytes(const OutOfBandThumbnail(uri: 'data:,')), isNull);
      expect(
        thumbnailBytes(
          const OutOfBandThumbnail(uri: 'https://x.example/t.png'),
        ),
        isNull,
      );
      expect(thumbnailBytes(null), isNull);
    });

    test(
      'a thumbnail too big to decode is refused on the bytes, not the claim',
      () {
        // The claim and the bytes disagree often enough that the claim has to
        // lose: the limit bounds what this client allocates, and only the bytes
        // say what that is.
        final lying = OutOfBandThumbnail.inline(
          uri: 'https://x.example/t.png',
          bytes: List<int>.filled(kMaxInlineThumbnailBytes + 1, 0),
          size: 1,
        );
        expect(thumbnailBytes(lying), isNull);

        final modest = OutOfBandThumbnail.inline(
          uri: 'https://x.example/t.png',
          bytes: const [1, 2, 3],
          size: kMaxInlineThumbnailBytes * 100,
        );
        expect(thumbnailBytes(modest), isNotNull);
      },
    );
  });

  group('inline, on demand, or nothing', () {
    LinkPreview withTitle() => mergePreview(
      detectedUrl: 'https://example.com/a',
      announced: OutOfBandData.tryParse(
        url: 'https://example.com/a',
        title: 'Something',
      ),
    )!;

    test('a card that says more than the message is drawn inline', () {
      expect(
        onPolicy.display(context: plainContext, preview: withTitle()),
        PreviewDisplay.inline,
      );
    });

    test('a card holding only the URL is not', () {
      // A card with nothing but the address in it is the message again, and it
      // costs the reader a screen to learn nothing.
      final bare = mergePreview(detectedUrl: 'https://example.com/a')!;
      expect(
        onPolicy.display(context: plainContext, preview: bare),
        PreviewDisplay.onDemand,
      );
    });

    test('a card for an address the body never mentioned is not drawn inline', () {
      // The body is what the message is about. A picture drawn under a sentence
      // that never named the address is a picture of something the sender chose.
      final fromElement = mergePreview(
        detectedUrl: null,
        announced: OutOfBandData.tryParse(
          url: 'https://example.com/a',
          title: 'Something',
        ),
      )!;
      expect(
        onPolicy.display(context: plainContext, preview: fromElement),
        PreviewDisplay.onDemand,
      );
    });

    test('a code-span link is on demand, and still goes through the policy', () {
      // On demand is not a weaker `inline`: the fetch behind it runs the same
      // rules, and the only difference is that somebody has to press something.
      final policy = onPolicy;
      final preview = withTitle();
      expect(
        policy.display(
          context: plainContext,
          preview: preview,
          fromCodeSpan: true,
        ),
        PreviewDisplay.onDemand,
      );
      expect(
        policy.mayFetch(context: plainContext, url: preview.url),
        isA<PreviewAllowed>(),
      );
      expect(
        policy.mayFetch(
          context: const PreviewContext(sender: 'p@example.org', blocked: true),
          url: preview.url,
        ),
        isA<PreviewRefused>(),
      );
    });

    test('a thumbnail with no bytes we can decode is not drawn', () {
      // Drawing a picture we have to fetch first is a second request to a second
      // host, so a card that cannot be drawn without one waits for a tap.
      final preview = mergePreview(
        detectedUrl: 'https://example.com/a',
        announced: OutOfBandData.tryParse(
          url: 'https://example.com/a',
          title: 'Something',
          thumbnail: const OutOfBandThumbnail(uri: 'https://cdn.example/t.png'),
        ),
      )!;
      expect(
        onPolicy.display(context: plainContext, preview: preview),
        PreviewDisplay.onDemand,
      );
    });

    test('a small thumbnail is drawn', () {
      final preview = mergePreview(
        detectedUrl: 'https://example.com/a',
        announced: OutOfBandData.tryParse(
          url: 'https://example.com/a',
          thumbnail: OutOfBandThumbnail.inline(
            uri: 'data:image/png;base64,AAAA',
            bytes: const [1, 2, 3],
          ),
        ),
      )!;
      expect(
        onPolicy.display(context: plainContext, preview: preview),
        PreviewDisplay.inline,
      );
    });

    test('an on-demand preview is not fetched anyway', () async {
      // The button exists so that a request is not made before somebody asked
      // for one. A helper whose name does not mention buttons fetching them is
      // how that promise gets broken.
      final fetcher = RecordingFetcher();
      final loaded = await loadPreview(
        policy: onPolicy,
        fetcher: fetcher,
        body: 'https://example.com/a',
        context: plainContext,
      );
      expect(loaded, isNull);
      expect(fetcher.asked, isEmpty);
    });
  });
}
