# Roadmap

[The central question](https://github.com/acmiyaguchi/lemma-machines/issues/29) is when a property proved about a model also holds for the policy running in a host application.
The [preservation contract](preservation.md) describes the evidence we have today.

## Specify what the host libraries share

Use Fennel and Hy to document how a declaration becomes [portable IR](portable-ir.md).
An independent implementer should be able to predict which declarations are accepted, how expressions evaluate and when host arithmetic changes the result.

- [Map declarations to IR](https://github.com/acmiyaguchi/lemma-machines/issues/30) and [specify typing rules](https://github.com/acmiyaguchi/lemma-machines/issues/31).
- [Define expression evaluation](https://github.com/acmiyaguchi/lemma-machines/issues/32) and [state arithmetic assumptions](https://github.com/acmiyaguchi/lemma-machines/issues/33).
- [Test both hosts against handwritten expectations](https://github.com/acmiyaguchi/lemma-machines/issues/34), including cases where different actions produce identical states.

## Try TypeScript before Clojure

The [TypeScript experiment](https://github.com/acmiyaguchi/lemma-machines/issues/35) starts with the [capped counter](../portable/machines/counter.hy).
Compare the normalized IR with both existing exports, replay the same observations in JavaScript and check a finite model derived from the TypeScript export.
Report each result separately, including any mismatch and the assumptions required for agreement.
Use those findings to decide whether to extend the prototype beyond the counter.

See the [research journal](research-journal.md) for the reasoning behind this order.
