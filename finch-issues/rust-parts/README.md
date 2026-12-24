# Dependencies and Rust parts

Four faults of Finch's build tool, found while writing [RFC 0001 of `wisp_cli`](../../crates/wisp_cli/rfcs/0001-packages-and-shipping.md). Each folder is one small program. Run on 24 December 2026 with the installed `finch 0.1.0` on macOS arm64.

**Run again the same day with finch-lang `24703b7e`:** 1, 3 and 4 are fixed. 1 prints `1 2`, 3 is an error that names the key, and 4 only links. 2 is as below.

Run the commands in this folder. They write `target/` and `.finch-cache/`; `finch clean --manifest-path …` removes both. `…` stands for this folder in the output.

## 1. Two packages cannot both have `[rust.native]`

`one` and `two` each wrap a Rust crate of their own, and both call it `native`.

```sh
finch run --manifest-path same-name/app/finch.toml
```

Expected: `1 2`. Whoever uses two libraries cannot change the names inside them.

Actual, with status 1:

```text
   Compiling one v0.1.0 (…/same-name/one)
   Compiling two v0.1.0 (…/same-name/two)
error[E0912]: invalid FFI contract in `[rust.native]`: conflicting `[rust.native]` imports in one program. Use distinct aliases in finch.toml
```

## 2. A Rust path may lead out of the package

`app` names `../elsewhere`, which is not part of it. That is convenient for a package on this machine, and wrong for one that was fetched.

```sh
finch run --manifest-path path-outside/app/finch.toml
```

Expected: an error, at least for a package from elsewhere. Finch has no such packages yet, so this is a rule to add with them.

Actual:

```text
   Compiling app v0.1.0 (bin `app`)
     Running `…/path-outside/app/target/debug/app`
7
```

## 3. `version` and `features` are accepted and mean nothing

`bird` is version 0.1.0, and Finch has no features. `app` asks for `version = "99.0.0", features = ["none"]`.

```sh
finch run --manifest-path ignored-keys/app/finch.toml
```

Expected: an error that names the key.

Actual:

```text
   Compiling bird v0.1.0 (…/ignored-keys/bird)
   Compiling app v0.1.0 (bin `app`)
     Running `…/ignored-keys/app/target/debug/app`
3
```

## 4. A changed Rust part compiles all Finch code again

The last build changes one number in Rust and nothing in Finch.

```sh
cd compiles-again
finch build -v
finch build -v
cp -p target/debug/deps/app.finch.o before.o
perl -pi -e 's/^    1$/    2/' rust/src/lib.rs
finch build -v
cmp before.o target/debug/deps/app.finch.o && echo "same object"
./target/debug/app
```

Expected: the third build only links, since the object file made from Finch stays the same.

Actual:

```text
   Compiling app v0.1.0 (bin `app`)
    Finished `debug` profile target(s)
       Fresh app v0.1.0 (bin `app`)
    Finished `debug` profile target(s)
   Compiling app v0.1.0 (bin `app`)
    Finished `debug` profile target(s)
same object
2
```

The new object file has a later time and the same bytes. Here that costs nothing one could notice. The starter of `wisp new` took 2.0 to 2.2 s after such a change, and 0.05 s without one. The reason is in `build_binary` in `crates/finch-pkg/src/linker.rs`: if the native archives differ, it goes on to check and compile the package before it links. The object file is kept only in debug builds on macOS.

Afterwards, put the 1 back and delete `before.o`.
