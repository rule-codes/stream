# stream

Use this package when bytes arrive or leave in order, over a socket, a pipe, TLS or memory, and the code above must not depend on which one.

Class: atom.

Licence: AGPL 3.0 only, or the [commercial licence](https://rule.codes/licence), from €1,000 a year.

## Install

- `.package(url: "https://github.com/rule-codes/stream", branch: "main")`
- `.product(name: "Stream", package: "stream")`
- `.product(name: "Stream Test Support", package: "stream")`

## Products

- `Stream` (library)
- `Stream Test Support` (library)

## Platforms

- macOS 27
- iOS 27
- tvOS 27
- watchOS 27
- visionOS 27

## Laws

- `Stream.Laws.abandonment(of:traits:)`
- `Stream.Laws.completion(of:traits:)`
- `Stream.Laws.concurrency(of:traits:)`
- `Stream.Laws.cut(of:traits:)`
- `Stream.Laws.emptiness(of:traits:)`
- `Stream.Laws.end(of:traits:)`
- `Stream.Laws.independence(of:traits:)`
- `Stream.Laws.limit(of:_:)`
- `Stream.Laws.order(of:traits:)`
- `Stream.Laws.pieces(of:_:)`
- `Stream.Laws.reading(of:traits:)`
- `Stream.Laws.refusal(of:traits:)`
- `Stream.Laws.room(of:traits:)`
- `Stream.Laws.session(of:traits:)`
- `Stream.Laws.simultaneity(of:traits:)`
- `Stream.Laws.skipping(of:_:_:)`
- `Stream.Laws.surrender(of:_:)`
- `Stream.Laws.truncation(of:_:)`
- `Stream.Laws.violations(traits:milliseconds:of:)`
- `Stream.Laws.waking(of:traits:)`
- `Stream.Laws.writing(of:traits:)`
