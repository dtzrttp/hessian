# hessian

纯 MoonBit 的 Hessian 2.0 库，可编解码二进制数据、保留对象图中的共享与循环引用、读写 RPC 报文。

**对接 Java hessian-lite 时，编码和解码都要传 `format=Java`**，包括 RPC。默认使用 Hessian 2.0 草案。两种格式的 `0x5f` 无法从字节自动区分，选错会静默读出不同数值。

| 值 | 默认 `Standard` | `format=Java` |
| --- | --- | --- |
| `12.25` | `5f 41 44 00 00`（float32） | `5f 00 00 2f da`（有符号整数乘以 0.001） |
| `🌍` | `02 f0 9f 8c 8d`（UTF-8） | `02 ed a0 bc ed bc 8d`（CESU-8） |
| Fault 的 `code` | [规范 §4.4.2](http://hessian.caucho.com/doc/hessian-ws.html) 列出的五种代码 | 可用非空自定义代码 |
| Fault 的 `message` | 字符串 | 字符串或 null |

**安装**　在调用方模块运行 `moon add dtzrttp/hessian`，在调用包的 `moon.pkg` 中加入 `import { "dtzrttp/hessian" }`。

**编解码**

```moonbit
fn main raise {
  let bytes = @hessian.encode(String("你好，🌍"), format=Java)
  guard @hessian.decode(bytes, format=Java) is String(s) else { fail("expected string") }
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
| 连续分包、连续信封及其头尾字段 | 信封压缩、加密 |

值、RPC 和信封的 `max_depth` 默认为 256，可设为 0–512。根节点计 0，回指不增加深度。编码期间会临时借用复合值的数组首项，返回或报错时恢复，请勿并发访问同一对象图。Native 下用完循环图后请断开回边。协议处理程序可传 `allow_reserved=true` 使用 `_hessian_` 保留方法名。

**运行**（moonc ≥ 1.0.0-rc1）

```sh
git clone https://github.com/dtzrttp/hessian.git
cd hessian
moon version --all
moon update
moon fmt --check
moon check --deny-warn --target all
moon test --target all
moon test --release --target all
moon build
moon build --target native
moon run samples/graph  # shared = true, cycle = true
moon run samples/http   # 本机 HTTP POST，add2(2, 3) = 5
```

**复核 Java 互通**　运行 `moon test interop_test.mbt`。六项测试使用 OpenJDK 25 和 `org.apache.dubbo:hessian-lite:4.0.5` 生成的字节，覆盖千分值的浮点舍入。[测试源码](https://github.com/dtzrttp/hessian/blob/main/interop_test.mbt)列出输入和预期结果，测试无需 JVM。

**致谢**　参考 Hessian 2.0 [序列化规范](http://hessian.caucho.com/doc/hessian-serialization.html)和 [Web 服务规范](http://hessian.caucho.com/doc/hessian-ws.html)，与 [dubbo-hessian-lite](https://github.com/apache/dubbo-hessian-lite) 4.0.5（Apache-2.0）做双向验证。纯 MoonBit 独立实现，未复制参考项目代码。[MIT](LICENSE)。
