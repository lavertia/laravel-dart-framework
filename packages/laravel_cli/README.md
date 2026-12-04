# Laravel Dart CLI

Standalone launcher, no framework runtime dependencies. Dart >=3.10.

    dart install https://github.com/lavertia/laravel-dart-framework.git --git-path packages/laravel_cli
    laravel --cli-version

Ensure the Dart installation bin directory is on PATH (see https://dart.dev/tools/dart-install and the installation output). Do not overwrite an existing unrelated laravel command, e.g. the PHP Laravel installer. If a conflict exists, use the project's dart run bin/artisan.dart or install under a separately managed PATH. Do not use --overwrite blindly.

Inside a trusted Laravel Dart starter or a subdirectory:

    laravel migrate
    laravel make:model Product products
    laravel serve

The launcher finds the nearest .laravel-dart marker with content laravel-dart-v1, then runs the project's own bin/artisan.dart using Dart on PATH, preserving arguments, working directory, standard input/output and exit code. It does not install project dependencies automatically beyond dart run behavior. It executes project code with the current user's permissions; never run it inside an untrusted repository. No arbitrary shell interpolation. Global installation is AOT, but project commands still use Dart JIT; deploy the existing compiled artisan bundle for native runtime. Unix CI checks invocation from nested directories and exit propagation; Windows and interactive signal behavior are not yet independently verified.
