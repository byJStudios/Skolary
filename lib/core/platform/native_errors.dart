import 'native_errors_stub.dart'
    if (dart.library.io) 'native_errors_io.dart'
    as platform;

bool isSocketFailure(Object error) => platform.isSocketFailure(error);
bool isFileSystemFailure(Object error) => platform.isFileSystemFailure(error);
