import 'trail_storage.dart';

TrailStorage platformStorage() =>
    throw UnsupportedError('No durable trail storage on this platform');
