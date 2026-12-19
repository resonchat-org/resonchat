// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';
import 'package:xml/xml.dart';

import 'package:resonchat/protocols/xmpp/roster/vcard.dart';

/// Parses a card body exactly as a server would have sent it inside the
/// vcard-temp namespace.
VCard? parse(String body) => parseVCard(
  XmlDocument.parse('<vCard xmlns="$vCardTempNamespace">$body</vCard>')
      .rootElement,
);

/// The name a contact carrying this card body would be shown as.
String nameFor(String body, [String jid = 'bob@example.test']) {
  final card = parse(body);
  return card == null ? '<no card>' : preferredDisplayName(card, jid);
}

void main() {
  test('XEP-0054 structured contact data survives an IQ response', () {
    final card = parseVCardResponse('''
      <iq type="result"><vCard xmlns="vcard-temp">
        <ORG><ORGNAME>Example</ORGNAME><ORGUNIT>Lab</ORGUNIT></ORG>
        <TEL><HOME/><NUMBER>123</NUMBER></TEL>
        <TEL><PREF/><VOICE/><NUMBER>456</NUMBER></TEL>
        <EMAIL><INTERNET/><USERID>bob@example.org</USERID></EMAIL>
        <ADR><EXTADD>Suite 1</EXTADD><PCODE>10000</PCODE><CTRY>US</CTRY></ADR>
        <DESC>First line
Second line</DESC>
      </vCard></iq>''')!;
    expect(card.phone, '456');
    expect(card.email, 'bob@example.org');
    expect(card.organisation, 'Example');
    expect(card.address?.oneLine, 'Suite 1, 10000, US');
    expect(card.note, 'First line\nSecond line');
  });

  group('parsing', () {
    test('reads every property clients actually send', () {
      final card = parse('''
        <FN>Robert Smith</FN>
        <N><FAMILY>Smith</FAMILY><GIVEN>Robert</GIVEN><ADDITIONAL>Q</ADDITIONAL></N>
        <NICKNAME>Rob</NICKNAME>
        <ORG><ORGNAME>Example Corp</ORGNAME></ORG>
        <TITLE>Engineer</TITLE>
        <ROLE>Keeper of the build</ROLE>
        <URL>https://example.test/~rob</URL>
        <ADR><STREET>1 Example Way</STREET><LOCALITY>Woodstock</LOCALITY><REGION>NY</REGION><PCODE>12401</PCODE><CTRY>US</CTRY></ADR>
        <TEL><NUMBER>+44 1234 567890</NUMBER></TEL>
        <EMAIL><USERID>rob@example.test</USERID></EMAIL>
        <BDAY>1970-01-01</BDAY>
        <DESC>Met at a conference.</DESC>
      ''')!;
      expect(card.formattedName, 'Robert Smith');
      expect(card.structuredName?.family, 'Smith');
      expect(card.structuredName?.given, 'Robert');
      expect(card.structuredName?.additional, 'Q');
      expect(card.nickname, 'Rob');
      expect(card.organisation, 'Example Corp');
      expect(card.jobTitle, 'Engineer');
      expect(card.role, 'Keeper of the build');
      expect(card.url, 'https://example.test/~rob');
      expect(card.phone, '+44 1234 567890');
      expect(card.email, 'rob@example.test');
      expect(card.birthday, '1970-01-01');
      expect(card.note, 'Met at a conference.');
      expect(card.address?.oneLine, '1 Example Way, Woodstock, NY, 12401, US');
    });

    test('assemble sparse names and omit empty structures', () {
      expect(
        nameFor(
          '<N><PREFIX>Dr</PREFIX><FAMILY>Smith</FAMILY><GIVEN>Robert</GIVEN>'
          '<SUFFIX>PhD</SUFFIX></N>',
        ),
        'Dr Robert Smith PhD',
      );
      expect(nameFor('<N><FAMILY>Cher</FAMILY></N>'), 'Cher');
      final empty = parse('<N><GIVEN>  </GIVEN></N><ADR/>')!;
      expect(empty.structuredName, isNull);
      expect(empty.address, isNull);
    });

    test(
      'ignore parameters, unknown tags and nested markup in simple fields',
      () {
        final card = parse(
          '<X/><FN>Alex <b>Chen</b></FN><FN>Later</FN>'
          '<TEL><WORK/><PREF/><NUMBER>123</NUMBER></TEL><DESC><![CDATA[A & B]]></DESC>',
        )!;
        expect(card.formattedName, 'Alex');
        expect(card.phone, '123');
        expect(card.note, 'A & B');
      },
    );

    test(
      'prefer usable marked values, otherwise take the first usable one',
      () {
        expect(
          parse('<TEL><NUMBER>1</NUMBER></TEL><TEL><NUMBER>2</NUMBER></TEL>')!
              .phone,
          '1',
        );
        expect(nameFor('<NICKNAME/><NICKNAME>Rob</NICKNAME>'), 'Rob');
        expect(
          nameFor('<NICKNAME>work</NICKNAME><NICKNAME><PREF/>Rob</NICKNAME>'),
          'Rob',
        );
      },
    );
  });

  test(
    'display priority is nickname, FN, structured name, then sanitized JID',
    () {
      const structured = '<N><GIVEN>Robert</GIVEN></N>';
      const full = '<FN>Bob</FN>$structured';
      expect(nameFor('<NICKNAME>Rob</NICKNAME>$full'), 'Rob');
      expect(nameFor('<NICKNAME>\u200D</NICKNAME>$full'), 'Bob');
      expect(nameFor('<FN> </FN>$structured'), 'Robert');
      for (final body in [
        '',
        '<ORG>Company</ORG>',
        '<FN/><N/><NICKNAME> </NICKNAME>',
      ]) {
        expect(nameFor(body, 'b\u200Dob@example.test'), 'bob@example.test');
      }
      expect(nameFor('', ''), '');
      expect(
        preferredDisplayName(
          const VCard(formattedName: 'A\u200Dlex  Chen'),
          '',
        ),
        'Alex Chen',
      );
    },
  );

  test(
    'strip control and direction marks without consuming neighbouring text',
    () {
      for (final mark in [
        '\u200D',
        '\u200C',
        '\u200B',
        '\u202E',
        '\u202D',
        '\u00AD',
        '\x01',
        '\x7f',
        '\x9f',
        '\uD800',
        '\u2066',
        '\uFEFF',
      ]) {
        expect(
          sanitiseVCardLine('A${mark}B'),
          'AB',
          reason: mark.codeUnits.toString(),
        );
      }
      expect(
        parse('<DESC>&quot;A &amp; B&quot; 😀</DESC>')!.note,
        '"A & B" 😀',
      );
    },
  );

  test('names collapse whitespace while notes preserve one blank line', () {
    for (final space in ['\n', '\r', '\t', '\u00a0', '  ', '\u3000']) {
      final clean = sanitiseVCardLine('  a${space}b ');
      expect(clean, 'a b');
      expect(sanitiseVCardLine(clean), clean);
      expect(sanitiseVCardLine(space), isNull);
    }
    expect(sanitiseVCardText('\na\n\n\n\nb\n'), 'a\n\nb');
  });

  test('length limits count runes and discard trailing marks', () {
    final value = '😀' * 10000;
    final card = parse(
      '<FN>$value</FN><NICKNAME>$value</NICKNAME><DESC>$value</DESC>',
    )!;
    expect(card.formattedName, '😀' * maxVCardNameLength);
    expect(card.nickname, card.formattedName);
    expect(card.note, '😀' * maxVCardTextLength);
    expect(sanitiseVCardLine('a\u0301b', maxLength: 2), 'a');
    expect(sanitiseVCardLine('a\u0301', maxLength: 2), 'a');
    expect(sanitiseVCardLine('a b', maxLength: 2), 'a');
  });

  test('initial prefers a letter, then a digit, then the address', () {
    for (final (input, expected) in [
      ('404 Not Found', 'N'),
      ('404', '4'),
      ('🔥', 'B'),
      ('́', 'B'),
      ('́alex', 'A'),
      ('ß', 'ß'),
      ('王五', '王'),
      ('አ', 'አ'),
      ('ᏣᎳᎩ', 'Ꮳ'),
      ('alice', 'A'),
    ]) {
      expect(vcardInitial(input, 'bob@example.test'), expected, reason: input);
    }
    expect(vcardInitial('', ''), '?');
    expect(vcardInitial('ქართველი', '').runes.length, 1);
  });

  test('ignore unrelated namespaces and malformed responses', () {
    expect(
      parseVCardResponse('<vCard xmlns="other"><FN>Bob</FN></vCard>'),
      isNull,
    );
    for (final xml in [
      '',
      '<iq type="result"/>',
      '<iq type="error"><error/></iq>',
      '<vCard><FN>Alex</vCard>',
      'not xml <<<',
    ]) {
      expect(parseVCardResponse(xml), isNull, reason: xml);
    }
  });

  test('photo type comes from decoded bytes', () {
    final photo = parse(
      '<PHOTO><TYPE>image/gif</TYPE><BINVAL>iVBORw==</BINVAL></PHOTO>',
    )!.photo!;
    expect(photo.mimeType, 'image/png');
    expect(photo.bytes, [137, 80, 78, 71]);
  });

  test('ignore external, invalid, oversized and non-image photos', () {
    for (final value in [
      '<EXTVAL>https://example.org/p</EXTVAL>',
      for (final data in ['!!!!', 'bm9wZQ==', 'A' * (maxVCardPhotoBase64 + 1)])
        '<BINVAL>$data</BINVAL>',
    ]) {
      expect(parse('<PHOTO>$value</PHOTO>')!.photo, isNull);
    }
  });
}
