# hessian

纯 MoonBit 的 Hessian 2.0 序列化与 RPC 库，在调用方 `moon.pkg` 中加入 `import { "dtzrttp/hessian" }` 即可使用。

**编解码**

```moonbit
fn main raise {
  let bytes = @hessian.encode(String("你好，🌍"))
  guard @hessian.decode(bytes) is String(s) else { fail("expected string") }
  println(s)
}
```

**循环引用**

```moonbit
fn main raise {
  let items = []
  let root : @hessian.Value = List(None, items)
  items.push(root)
  let copy = @hessian.decode(@hessian.encode(root))
  guard copy is List(_, xs) else { fail("expected list") }
  println(physical_equal(copy, xs[0])) // true
  items.clear()
  xs.clear()
}
```

**RPC 调用**

```moonbit
fn main raise {
  let name = @hessian.overload("add", ["int", "int"])
  let call = @hessian.encode_message(Call(name, [Int(2), Int(3)]))
  guard @hessian.decode_message(call) is Call(_, [Int(a), Int(b)]) else { fail("bad call") }
  let reply = @hessian.encode_message(Reply(Int(a + b)))
  println(@hessian.decode_message(reply) is Reply(Int(5)))
}
```

| 支持 | 不支持 |
| --- | --- |
| 全部标量、紧凑编码、UTF-16 计长分块 | 反射与自动类型映射框架 |
| List、Map、类与对象、三类引用表 | Dubbo 私有扩展 |
| Call、Reply、Fault、方法重载 | Hessian 1.0 旧报文 |
| 信封头尾和原始分包 | 信封压缩、加密 |

默认按规范把 `0x5f` 读作 IEEE float32。与 hessian-lite 互通时，编解码两端传 `format=Java`，使用千分值和 Java 代理对编码。嵌套深度上限为 256，根节点计 0。Native 下用完循环图后请断开回边。

**运行**

```sh
moon version --all
moon fmt --check
moon check --deny-warn
moon test --target all
moon build --target native
moon run samples/graph  # shared = true, cycle = true
moon run samples/http   # 本机 HTTP POST，add2(2, 3) = 5
```

**致谢**　参考 Hessian 2.0 [序列化规范](https://hessian.caucho.com/doc/hessian-serialization.html)和 [Web 服务规范](https://hessian.caucho.com/doc/hessian-ws.html)，与 [dubbo-hessian-lite](https://github.com/apache/dubbo-hessian-lite)（Apache-2.0）做双向验证。纯 MoonBit 独立实现，未复制参考项目代码。[MIT](LICENSE)。
