// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

// Mozilla Firefox Translations (MPL-2.0). Snapshot of the lightweight 2.x
// releases from the translations-models Remote Settings collection.
// https://github.com/mozilla/translations
// Keep model, vocabularies and lexical shortlist on the same revision.

import 'package:resonchat/translate/local_models.dart';

const _cdn =
    'https://firefox-settings-attachments.cdn.mozilla.net/'
    'main-workspace/translations-models/';

const translationModels = <TranslationModel>[
  TranslationModel(
    from: 'ar',
    to: 'en',
    version: '2.2',
    files: [
      ModelFile(
        name: 'lex.50.50.aren.s2t.bin',
        url: '${_cdn}856e509e-56c6-4b05-ab20-acd66650eaf0.bin',
        bytes: 4627200,
        sha256:
            '4b45f14dbea40d368093a13563fc1ca48457ee70c1291c82b206f3baff210081',
      ),
      ModelFile(
        name: 'model.aren.intgemm.alphas.bin',
        url: '${_cdn}d66f948a-452f-45d4-adc1-e9cb9acb8766.bin',
        bytes: 31561787,
        sha256:
            '7b7af0282dc5f4d8805b9a298c2fa828967e3f09ca10f1942ebeea0b2cfc12fa',
      ),
      ModelFile(
        name: 'vocab.aren.spm',
        url: '${_cdn}2dc6ab68-1f3e-4149-9c7c-d3dc1e6f70c3.spm',
        bytes: 860035,
        sha256:
            '51b4ee3f828d10015464523d0b4f5a6c086b0b2a9bde716a581001cf6c260366',
      ),
    ],
  ),
  TranslationModel(
    from: 'de',
    to: 'en',
    version: '2.0',
    files: [
      ModelFile(
        name: 'lex.50.50.deen.s2t.bin',
        url: '${_cdn}d0e4efcb-6145-43db-a69e-568904cc2925.bin',
        bytes: 4945796,
        sha256:
            '113b98460468360cca68c042e1cddf49c4e1931cbb975ed04349c9a3bd607010',
      ),
      ModelFile(
        name: 'model.deen.intgemm.alphas.bin',
        url: '${_cdn}f44b1b1b-9df6-4ece-971e-0e5ce96fae54.bin',
        bytes: 31561787,
        sha256:
            '3e6f7c2c2425d10824797270b382bee718ff34af2cab9308841c82ca46dc6f20',
      ),
      ModelFile(
        name: 'vocab.deen.spm',
        url: '${_cdn}8ad4d93e-21e6-4862-81d5-c1c3a7d0767b.spm',
        bytes: 810073,
        sha256:
            '69f730becafa48e3bb2c244eab66456877c08959a02f2bd5519b5a3088b62f9c',
      ),
    ],
  ),
  TranslationModel(
    from: 'en',
    to: 'ar',
    version: '2.2',
    files: [
      ModelFile(
        name: 'lex.50.50.enar.s2t.bin',
        url: '${_cdn}d821aec4-485b-4747-b643-6e63cda5117d.bin',
        bytes: 3139692,
        sha256:
            '2b7194817c5dd9225ca90c0d908cc92e1d6d1f45625781a5feb037ac568d6a61',
      ),
      ModelFile(
        name: 'model.enar.intgemm.alphas.bin',
        url: '${_cdn}e282aa49-a77e-466e-b1b7-f98f34a9ea58.bin',
        bytes: 31561787,
        sha256:
            'ae659d7045fc2e5d6ba50583586a5d94ee4358d92c019847e37b57a0e627faa8',
      ),
      ModelFile(
        name: 'vocab.enar.spm',
        url: '${_cdn}793d9667-7929-4375-855d-96bbed2f113d.spm',
        bytes: 863591,
        sha256:
            '8d93c54aa5e2044c416ec680b5ff9af0227bd698521666e8b1a1ea1b041fbae8',
      ),
    ],
  ),
  TranslationModel(
    from: 'en',
    to: 'de',
    version: '2.1',
    files: [
      ModelFile(
        name: 'lex.50.50.ende.s2t.bin',
        url: '${_cdn}bc072b1a-7749-43f7-9fe0-34a6dff10c4a.bin',
        bytes: 4347672,
        sha256:
            '7ed39f1cffbd68a27ddf05bbfe068de2060f1d7e69f1a20e27ae923551dd7393',
      ),
      ModelFile(
        name: 'model.ende.intgemm.alphas.bin',
        url: '${_cdn}23db71e7-b6d9-45eb-a47d-0290d7d8ef63.bin',
        bytes: 31561787,
        sha256:
            '8df29d9494d19f47fd5d97c6a73474c6f657e9f81c1a607c431d02befdf3810f',
      ),
      ModelFile(
        name: 'vocab.ende.spm',
        url: '${_cdn}261225ea-5a52-455b-981c-7d09c6e6da3c.spm',
        bytes: 810073,
        sha256:
            '69f730becafa48e3bb2c244eab66456877c08959a02f2bd5519b5a3088b62f9c',
      ),
    ],
  ),
  TranslationModel(
    from: 'en',
    to: 'es',
    version: '2.1',
    files: [
      ModelFile(
        name: 'lex.50.50.enes.s2t.bin',
        url: '${_cdn}1834a61e-0331-4c4a-bbc0-dda02afa8188.bin',
        bytes: 4198436,
        sha256:
            '7d51237c0a07027dcd61643cfbbb0f8c48597d19907ef53d2cae9d6bec2cf25c',
      ),
      ModelFile(
        name: 'model.enes.intgemm.alphas.bin',
        url: '${_cdn}a4ba0e94-16de-4058-9a44-5bbbbb3c8640.bin',
        bytes: 31561787,
        sha256:
            '3b1c399511c01c84c36fae5c0524df44096288efdc8236e182b5c97d7ad2244c',
      ),
      ModelFile(
        name: 'vocab.enes.spm',
        url: '${_cdn}170634fd-511a-4a28-b723-0a1025c67feb.spm',
        bytes: 816054,
        sha256:
            '5ae254fa9b15aa182e70fd2a6186b1333c63a29a48043a9224c6aa4fcac058ad',
      ),
    ],
  ),
  TranslationModel(
    from: 'en',
    to: 'fr',
    version: '2.0',
    files: [
      ModelFile(
        name: 'lex.50.50.enfr.s2t.bin',
        url: '${_cdn}293d1823-ff05-48c9-837b-cff8fd33f197.bin',
        bytes: 4372936,
        sha256:
            '2585ed98d3af0bc949865aedeb390493d591f56870814376e73e4144c41ed059',
      ),
      ModelFile(
        name: 'model.enfr.intgemm.alphas.bin',
        url: '${_cdn}e0d7f3ee-163a-4b0a-8e44-8b208b39477d.bin',
        bytes: 31561787,
        sha256:
            '6322e296d4fecfe395a8d5723da4ec37ecbe6d7613bb1dfcf4b28e2a47498b68',
      ),
      ModelFile(
        name: 'vocab.enfr.spm',
        url: '${_cdn}c7c1bcf3-71f6-425a-a6ed-403bd9a0a759.spm',
        bytes: 814404,
        sha256:
            '783abf3abe075afdf8d85d233994bef2c3a064e935ab1bed946820aff6ac002a',
      ),
    ],
  ),
  TranslationModel(
    from: 'en',
    to: 'it',
    version: '2.1',
    files: [
      ModelFile(
        name: 'lex.50.50.enit.s2t.bin',
        url: '${_cdn}3730ff60-2291-4c87-888d-2dc4593b20db.bin',
        bytes: 4133192,
        sha256:
            '8b21914804625b2777dae7fdb636eb78f02a3eb8b7bceaa50f29ac740961da93',
      ),
      ModelFile(
        name: 'model.enit.intgemm.alphas.bin',
        url: '${_cdn}29ae0d70-5e37-49e8-8da6-3e2c58da61d1.bin',
        bytes: 31561787,
        sha256:
            '248f47568788ecc351da7e5e07064d4153b4f71e011364ae2c931ffeec4d1cc2',
      ),
      ModelFile(
        name: 'vocab.enit.spm',
        url: '${_cdn}d9d5ffa9-b919-4491-9ab6-3dec34459768.spm',
        bytes: 812724,
        sha256:
            '3ef0211d4ae6db21440892f180f2019fe2bfc110a330ffa9d2eca9665e4f2bc5',
      ),
    ],
  ),
  TranslationModel(
    from: 'en',
    to: 'ja',
    version: '2.3',
    files: [
      ModelFile(
        name: 'lex.50.50.enja.s2t.bin',
        url: '${_cdn}87258444-8fac-4d3c-a175-9275e9d10ffa.bin',
        bytes: 4128360,
        sha256:
            'edfb7eb47b98a2689b804ab3614c31b24f1257aa54b1154da3d85e1ae8152d9f',
      ),
      ModelFile(
        name: 'model.enja.intgemm.alphas.bin',
        url: '${_cdn}4e19636e-4644-4072-8a05-9ef695d4a3ae.bin',
        bytes: 43849787,
        sha256:
            '59ae659f9bb63e4f81f474fe3c03d3f4499434b5f9e779fab7c12a45f31fd562',
      ),
      ModelFile(
        name: 'srcvocab.enja.spm',
        url: '${_cdn}cdea5422-fe0d-4941-a653-ca090423e8f8.spm',
        bytes: 796275,
        sha256:
            '970c98d174fc01e0339fbabbf45af36a4be3f26f819ec1a5ea1189f71e091889',
      ),
      ModelFile(
        name: 'trgvocab.enja.spm',
        url: '${_cdn}5c1a663f-5736-4100-b681-c6737fe79cb5.spm',
        bytes: 827144,
        sha256:
            '3b3d9f8f3a034d98d0a476f1794fa79c01e4e98a967ceb6777a66ba2d03ec1e1',
      ),
    ],
  ),
  TranslationModel(
    from: 'en',
    to: 'ko',
    version: '2.1',
    files: [
      ModelFile(
        name: 'lex.50.50.enko.s2t.bin',
        url: '${_cdn}85738400-bea4-4284-ba4c-e47e465f5331.bin',
        bytes: 6449612,
        sha256:
            '96efba97d4bb93ab362e5569bea0f115184d2f68d63b67305ee663c18e32fbeb',
      ),
      ModelFile(
        name: 'model.enko.intgemm.alphas.bin',
        url: '${_cdn}29e88605-8576-4a8e-be94-a5ebb4a738f7.bin',
        bytes: 43849787,
        sha256:
            'ffe5ef2ce3f2e944055e35310bab186f6a70d533a0ee4394adf716a0e383afbb',
      ),
      ModelFile(
        name: 'srcvocab.enko.spm',
        url: '${_cdn}3d9dfbda-cd4f-445e-a69b-19e21e071385.spm',
        bytes: 791280,
        sha256:
            '8d4e3141868efd410eb86c2b60d41aa6bc6b46e4c4b2c0b85e3792493c69d802',
      ),
      ModelFile(
        name: 'trgvocab.enko.spm',
        url: '${_cdn}bef3bc40-bc91-4739-981d-c82a9d22fd31.spm',
        bytes: 815353,
        sha256:
            '2ece21b28dd7022d36127d17423a74dabf544787dfc1cf614f7b565f93a4a1d3',
      ),
    ],
  ),
  TranslationModel(
    from: 'en',
    to: 'pt',
    version: '2.1',
    files: [
      ModelFile(
        name: 'lex.50.50.enpt.s2t.bin',
        url: '${_cdn}c4192576-e76a-4edc-9346-1f90af10f6ae.bin',
        bytes: 3970340,
        sha256:
            'ccb4c31c9e1899d77a200e71a86958e6ef6c8649627d0bbf3f873b57d9f236bd',
      ),
      ModelFile(
        name: 'model.enpt.intgemm.alphas.bin',
        url: '${_cdn}357d1004-e004-4f93-bbb5-b6b90641e9b4.bin',
        bytes: 31561787,
        sha256:
            '07892fd2544ee79dcb643615d8f2debb9793fae16842e87c328e27a3dd26a770',
      ),
      ModelFile(
        name: 'vocab.enpt.spm',
        url: '${_cdn}e5688e52-a5c1-458b-9dbb-459fdcec0b7d.spm',
        bytes: 816726,
        sha256:
            'd9f46182823d5bbc84201252b2dfcac28f63e561f0ec827ed858f241864c9def',
      ),
    ],
  ),
  TranslationModel(
    from: 'en',
    to: 'ru',
    version: '2.1',
    files: [
      ModelFile(
        name: 'lex.50.50.enru.s2t.bin',
        url: '${_cdn}e88cc45c-0e0b-45d3-a957-8d1ba3a9b5aa.bin',
        bytes: 2774540,
        sha256:
            '4d91839726b960e70b6d05c53d0cffd16262832b1c0e1ea99d66f412dcc6a239',
      ),
      ModelFile(
        name: 'model.enru.intgemm.alphas.bin',
        url: '${_cdn}db6b48bb-b563-4ea1-bbf4-b033fa9cc482.bin',
        bytes: 31561787,
        sha256:
            '184cb5cda528eeefc0f75f5d0035d787b71d74af135e3c5608d01ae02ecfb920',
      ),
      ModelFile(
        name: 'vocab.enru.spm',
        url: '${_cdn}568807dd-9620-4c4d-a0b5-d651d64c0ab0.spm',
        bytes: 904455,
        sha256:
            '56ee63e14e8cb926c394242adc3ed7cc602644c3d33058cff2ce2959d52a6258',
      ),
    ],
  ),
  TranslationModel(
    from: 'en',
    to: 'zh',
    version: '2.2',
    files: [
      ModelFile(
        name: 'lex.50.50.enzh.s2t.bin',
        url: '${_cdn}da8fccc0-31df-4665-9703-96d36606e019.bin',
        bytes: 6506248,
        sha256:
            '4a5e5827788060f1d718a8132b69440929387514a045796e9b77f935db68c055',
      ),
      ModelFile(
        name: 'model.enzh.intgemm.alphas.bin',
        url: '${_cdn}a7ff7d5e-e67e-406c-a34b-a7edea35b10e.bin',
        bytes: 43849787,
        sha256:
            '4e5accc141373565ddc8fa1565bceaa8d0c3482a82cab8131c719ebcc6c2157c',
      ),
      ModelFile(
        name: 'srcvocab.enzh.spm',
        url: '${_cdn}ea98c52c-58dc-45d5-af23-38f2b029d020.spm',
        bytes: 806952,
        sha256:
            'bd9b65504acc6d9726dd281f7defc2adb7c2c22d0688fe2f84697de25197c8c5',
      ),
      ModelFile(
        name: 'trgvocab.enzh.spm',
        url: '${_cdn}bddbda68-d4d2-4317-a0a1-119caa47525e.spm',
        bytes: 772004,
        sha256:
            'aded6993c36e440284d11cec3f6b8aef9c0e43188a772d80be342a713adf223d',
      ),
    ],
  ),
  TranslationModel(
    from: 'es',
    to: 'en',
    version: '2.0',
    files: [
      ModelFile(
        name: 'lex.50.50.esen.s2t.bin',
        url: '${_cdn}a55a9cf2-8a8c-4942-a528-91e93d081746.bin',
        bytes: 4636248,
        sha256:
            'e2610211d3b9577d012638fe7e7e74ed7b4b708ce96b9e792e67c282a6492daa',
      ),
      ModelFile(
        name: 'model.esen.intgemm.alphas.bin',
        url: '${_cdn}d7256ea9-7731-4f15-866c-62998eef93b9.bin',
        bytes: 31561787,
        sha256:
            '4aed7734152ae0045d1a69ae49c86cfda18f53c61f90e95e1d1de1c7c7c3b033',
      ),
      ModelFile(
        name: 'vocab.esen.spm',
        url: '${_cdn}8695cc3d-7897-4c29-808b-bc983a93d1cd.spm',
        bytes: 816054,
        sha256:
            '5ae254fa9b15aa182e70fd2a6186b1333c63a29a48043a9224c6aa4fcac058ad',
      ),
    ],
  ),
  TranslationModel(
    from: 'fr',
    to: 'en',
    version: '2.0',
    files: [
      ModelFile(
        name: 'lex.50.50.fren.s2t.bin',
        url: '${_cdn}c4d99496-81bf-480f-b0bb-3aebacdcbe8e.bin',
        bytes: 4824120,
        sha256:
            '87c6752ea908f5f0347c10ac0cf7d80d9c2f4f20c81c90168f3e8230b56d4440',
      ),
      ModelFile(
        name: 'model.fren.intgemm.alphas.bin',
        url: '${_cdn}8ef78b1c-df6c-49fc-8cae-cf8c0c2a6630.bin',
        bytes: 31561787,
        sha256:
            '15f997bc0d13808b0b0fbd0786e684a3c8a52adcd8071844b76123fdacbf2b90',
      ),
      ModelFile(
        name: 'vocab.fren.spm',
        url: '${_cdn}11ecb9da-60dd-4b39-aa12-27883099294b.spm',
        bytes: 814404,
        sha256:
            '783abf3abe075afdf8d85d233994bef2c3a064e935ab1bed946820aff6ac002a',
      ),
    ],
  ),
  TranslationModel(
    from: 'it',
    to: 'en',
    version: '2.0',
    files: [
      ModelFile(
        name: 'lex.50.50.iten.s2t.bin',
        url: '${_cdn}122ac310-0f7b-40d5-b49d-bcee81077c85.bin',
        bytes: 4713616,
        sha256:
            '0700d6d70b30490e68ff9deca0b45b80310745b491855bde3a13e1692d0cbce1',
      ),
      ModelFile(
        name: 'model.iten.intgemm.alphas.bin',
        url: '${_cdn}a6e3de84-6612-4546-a4ef-b658ee23ca08.bin',
        bytes: 31561787,
        sha256:
            '21b70978ce2f3b4da7a06b5de86a09abe3acd30b9eee1b2ebb3582b9bad790bf',
      ),
      ModelFile(
        name: 'vocab.iten.spm',
        url: '${_cdn}51b5a437-9daa-481e-a9bc-311f2b3f490c.spm',
        bytes: 812724,
        sha256:
            '3ef0211d4ae6db21440892f180f2019fe2bfc110a330ffa9d2eca9665e4f2bc5',
      ),
    ],
  ),
  TranslationModel(
    from: 'ja',
    to: 'en',
    version: '2.1',
    files: [
      ModelFile(
        name: 'lex.50.50.jaen.s2t.bin',
        url: '${_cdn}4e6b3270-8a2f-491d-b717-f99749328622.bin',
        bytes: 9348172,
        sha256:
            '525f412f0d210536c2933c78ae395fa0bf2b5ee6cc5dda61ebc2e79410ebaee4',
      ),
      ModelFile(
        name: 'model.jaen.intgemm.alphas.bin',
        url: '${_cdn}2b066368-11b5-4cee-92e8-e6156b334f80.bin',
        bytes: 43977787,
        sha256:
            '3a603e20bfe1be86071913f9e23ab5129075bc0a8490151020ac4821e4f17302',
      ),
      ModelFile(
        name: 'vocab.jaen.spm',
        url: '${_cdn}6f4898e3-ebaa-4a79-a1af-93a4f65b96fa.spm',
        bytes: 1443222,
        sha256:
            '5cb217758bae05877bb3f0c2f612e4e7c1e4cb03c10db11f4a47098d7ae62919',
      ),
    ],
  ),
  TranslationModel(
    from: 'ko',
    to: 'en',
    version: '2.1',
    files: [
      ModelFile(
        name: 'lex.50.50.koen.s2t.bin',
        url: '${_cdn}66a51334-41dd-4f08-bd22-6016035d6904.bin',
        bytes: 8617516,
        sha256:
            'b26291f063ce216a74239275f0485534a38111203e59d42a2a56ba62d6eeb196',
      ),
      ModelFile(
        name: 'model.koen.intgemm.alphas.bin',
        url: '${_cdn}bf6d1f85-351f-4934-934d-8a7b0d118270.bin',
        bytes: 43977787,
        sha256:
            '7cb30cbc0a86e242084756445268a2346136771c92b884d9b4ebb077f67d5507',
      ),
      ModelFile(
        name: 'vocab.koen.spm',
        url: '${_cdn}409950da-3a7f-4a0a-bd3e-9f655d7150eb.spm',
        bytes: 1410063,
        sha256:
            '1c72b740ab793cdc3a8f16913dd6b4e806c77421077dd2d85edeb7be38418598',
      ),
    ],
  ),
  TranslationModel(
    from: 'pt',
    to: 'en',
    version: '2.0',
    files: [
      ModelFile(
        name: 'lex.50.50.pten.s2t.bin',
        url: '${_cdn}3a6531f9-2ab9-4164-852e-29d5242ceeaa.bin',
        bytes: 4634492,
        sha256:
            '2685d8b6530be92a4db4cc61f15a097eb114552be15cb6c1699e9d2d99d24470',
      ),
      ModelFile(
        name: 'model.pten.intgemm.alphas.bin',
        url: '${_cdn}6a2cb71f-cf08-431a-a4a2-22e450750408.bin',
        bytes: 31561787,
        sha256:
            '7b854f1ec5a485dd33efd7c1bc01dd7d5a57f566957c5e47722af333f0ce9157',
      ),
      ModelFile(
        name: 'vocab.pten.spm',
        url: '${_cdn}9f79e7dc-18ca-4ee7-ad79-2935e46b7d9a.spm',
        bytes: 816726,
        sha256:
            'd9f46182823d5bbc84201252b2dfcac28f63e561f0ec827ed858f241864c9def',
      ),
    ],
  ),
  TranslationModel(
    from: 'ru',
    to: 'en',
    version: '2.1',
    files: [
      ModelFile(
        name: 'lex.50.50.ruen.s2t.bin',
        url:
            '${_cdn}20260901210100--fd808a7b-0081-427d-83a5-7043bdd97a87--215ca362-0436-495d-b89d-542187b696cb.bin',
        bytes: 4397908,
        sha256:
            'c944e753f298bbdf6506388de7257fb48cbd12c83e2807e2c284fc323771895b',
      ),
      ModelFile(
        name: 'model.ruen.intgemm.alphas.bin',
        url:
            '${_cdn}20260901210056--9781ee2a-d15e-4fe8-893d-687193373fff--37b65106-c6cd-4ed2-a28e-3acd72725429.bin',
        bytes: 31561787,
        sha256:
            'aa0efa194b3dbd2da129ba0b8db8ef139126cb0914e57072f62061294746f1e2',
      ),
      ModelFile(
        name: 'vocab.ruen.spm',
        url:
            '${_cdn}20260901210058--222363ca-4a98-48a9-9162-65acdffc2572--ba370dc8-709d-42cd-b68c-83b912bd3e38.spm',
        bytes: 952371,
        sha256:
            'de8af5f87e231ee4016cec4bb482e6b584cb1ca34dcb624fc7b8398f25bb35df',
      ),
    ],
  ),
  TranslationModel(
    from: 'zh',
    to: 'en',
    version: '2.1',
    files: [
      ModelFile(
        name: 'lex.50.50.zhen.s2t.bin',
        url: '${_cdn}ae5f53d2-59ec-4aad-944d-999e50d6a65c.bin',
        bytes: 9219192,
        sha256:
            '8524dd4c93ffd7f0ae7be32f77a7c14fea7cdbbebe34ea6ad0ec368d5ddd8b13',
      ),
      ModelFile(
        name: 'model.zhen.intgemm.alphas.bin',
        url: '${_cdn}715efbde-c974-4696-981a-83c0c5f82ad5.bin',
        bytes: 43977787,
        sha256:
            '5cd149601802fc8a18124a1c1306144dbbedc058630c4ddb2d53aa76fa9c7c06',
      ),
      ModelFile(
        name: 'vocab.zhen.spm',
        url: '${_cdn}17ff5d42-6d4c-42f8-ad3c-b8042b5bafa7.spm',
        bytes: 1359697,
        sha256:
            'dff594318ab7d8b7b60b844ab98ebe6b932ae8045fab15235404c787715965b3',
      ),
    ],
  ),
];
