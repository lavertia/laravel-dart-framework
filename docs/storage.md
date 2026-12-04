# Phase 5A — private storage

Import package:laravel_dart_framework/storage.dart. Configure StorageManager({'private': LocalDisk('/srv/app/private')}) with StorageServiceProvider. Resolve the named disk from the application container, not from untrusted request input.

    final disk = app.container.make<StorageManager>().disk();
    await disk.put('reports/report-7.json', utf8.encode(jsonEncode({'ok': true})));
    final bytes = await disk.get('reports/report-7.json');

StorageDisk supports put/get/exists/delete. Keys are logical relative ASCII paths: 16 components, 512 characters total, max 120 per component. Reject traversal, absolute paths, encoded separators, hidden components, Windows device names and existing symlinks. Missing read returns null. File operations are asynchronous, bounded to 8 MiB by default (configurable up to 64 MiB), no streaming API yet. Writes snapshot bytes, write a same-parent temporary directory, flush file data, then rename. Atomic replacement tested on local POSIX filesystems; concurrent writers last-win. No guarantee of directory fsync/crash durability, network filesystem/Windows atomic semantics, cross-file transactions or content integrity checks.

The private root and all ancestors must be controlled by the service/deployment, outside any web document root. Set restrictive owner permissions and umask; the framework does not manage OS ACLs. Symlink checks mitigate existing links but are not race-proof against an adversary with filesystem write access; do not treat this as a hostile-process sandbox. Never expose a raw filesystem path. Authorize tenant/resource ownership before mapping a request to a storage key. No MIME sniffing/virus scanning, quotas across objects, public/signed URLs, S3/remote drivers, encryption at rest, direct HTTP upload/download or automatic orphan cleanup. Use external backup and maintenance. Never expose filesystem exception details. This begins Phase 5, not a production storage certification.

## Verification

[Phase 5A CI](https://github.com/lavertia/laravel-dart-framework/actions/runs/47300795387): 75 framework tests including three private-storage cases and native AOT storage smoke on Ubuntu Linux. Windows and network-filesystem atomic replacement are not verified.
