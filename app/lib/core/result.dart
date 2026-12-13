/// Minimal either-type for operations that can fail without throwing across
/// the repository boundary.
class Result<T> {
  const Result._(this.value, this.error);

  factory Result.ok(T value) => Result<T>._(value, null);
  factory Result.error(Object error) => Result<T>._(null, error);

  final T? value;
  final Object? error;

  bool get isOk => error == null;
  bool get isError => error != null;

  R when<R>({
    required R Function(T value) ok,
    required R Function(Object error) error,
  }) {
    if (this.error != null) return error(this.error!);
    return ok(value as T);
  }
}
