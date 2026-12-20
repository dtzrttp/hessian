///|
async fn main {
  let server = @web.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let headers : @web.Headers = { "Content-Type": "application/x-hessian" }
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      let (conn, _) = server.accept()
      defer conn.close()
      ignore(conn.read_request())
      let call = @hessian.decode_message(conn.read_all().binary())
      guard call is Call("add2", [Int(a), Int(b)]) else {
        fail("unexpected call")
      }
      conn.send_response(200, "OK", extra_headers=headers)
      conn.write(@hessian.encode_message(Reply(Int(a + b))))
      conn.end_response()
    })
    let url = "http://127.0.0.1:\{server.addr.port()}/math"
    let request = @hessian.encode_message(Call("add2", [Int(2), Int(3)]))
    let (response, body) = @web.post(url, request, headers~)
    guard response.code == 200 &&
      @hessian.decode_message(body.binary()) is Reply(Int(n)) else {
      fail("unexpected reply")
    }
    println("add2(2, 3) = \{n}")
  })
}
