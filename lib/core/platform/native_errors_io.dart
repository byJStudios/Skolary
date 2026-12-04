import 'dart:io';

bool isSocketFailure(Object error) => error is SocketException;
bool isFileSystemFailure(Object error) => error is FileSystemException;
