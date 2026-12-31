# stream

Use this package when bytes arrive or leave in order, over a socket, a pipe, TLS or memory, and the code above must not depend on which one.

Class: atom.

Licence: AGPL 3.0 only, or the [commercial licence](https://rule.codes/licence), from €2,000 a year.

## Install

- `.package(url: "https://github.com/rule-codes/stream", branch: "main")`
- `.product(name: "Stream", package: "stream")`
- `.product(name: "Stream Test Support", package: "stream")`

Module `Either` here has the same name as the one of pointfreeco/swift-prelude; to use both, write:

`.product(name: "Either", package: "swift-prelude", moduleAliases: ["Either": "PointFreeEither"])`

Module `Tagged` here has the same name as the one of pointfreeco/swift-tagged; to use both, write:

`.product(name: "Tagged", package: "swift-tagged", moduleAliases: ["Tagged": "PointFreeTagged"])`

## Products

- `Stream` (library)
- `Stream Test Support` (library)

## Platforms

- macOS 27
- iOS 27
- tvOS 27
- watchOS 27
- visionOS 27

## Interface

### Stream

- `Stream` (enum)
- `Stream.Decoded` (enum)
- `Stream.Decoder` (protocol)
- `Stream.Duplex` (struct)
- `Stream.Lines` (struct)
- `Stream.Lines.Message` (typealias)
- `Stream.Messages` (struct)
- `Stream.Messages.Failure` (enum)
- `Stream.Part` (struct)
- `Stream.Parts` (struct)
- `Stream.Parts.Fate` (enum)
- `Stream.Prefixed` (struct)
- `Stream.Reader` (protocol)
- `Stream.Writer` (protocol)

### Stream_Test_Support

- `Stream.Laws` (enum)
- `Stream.Laws.Got` (enum)
- `Stream.Laws.Kind` (enum)
- `Stream.Laws.Law` (typealias)
- `Stream.Laws.Pair` (struct)
- `Stream.Laws.Traits` (struct)
- `Stream.Laws.Violation` (struct)
- `Stream.Lockstep` (enum)
- `Stream.Lockstep.Duplex` (typealias)
- `Stream.Lockstep.Failure` (typealias)
- `Stream.Lockstep.Reader` (struct)
- `Stream.Lockstep.Writer` (struct)
- `Stream.Memory` (enum)
- `Stream.Memory.Duplex` (typealias)
- `Stream.Memory.Ends` (struct)
- `Stream.Memory.Failure` (enum)
- `Stream.Memory.Reader` (struct)
- `Stream.Memory.Writer` (struct)

## Laws

- `Stream.Laws.abandonment(of:traits:)`
- `Stream.Laws.completion(of:traits:)`
- `Stream.Laws.concurrency(of:traits:)`
- `Stream.Laws.cut(of:traits:)`
- `Stream.Laws.desertion(of:traits:)`
- `Stream.Laws.emptiness(of:traits:)`
- `Stream.Laws.end(of:traits:)`
- `Stream.Laws.independence(of:traits:)`
- `Stream.Laws.interruption(of:traits:)`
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
- `Stream.Laws.watch(milliseconds:_:)`
- `Stream.Laws.writing(of:traits:)`
