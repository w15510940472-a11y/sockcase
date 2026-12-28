///|
#external
type Socket

///|
#external
type Timer

///|
extern "js" fn local_endpoint(path : String) -> Bool =
  #| path => {
  #|   if (path.length === 0 || path.includes("\u0000")) return false;
  #|   if (process.platform !== "win32") return true;
  #|   const prefix = "\\\\.\\pipe\\";
  #|   return path.length > prefix.length && path.toLowerCase().startsWith(prefix);
  #| }

///|
extern "js" fn connect_local(
  path : String,
  connected : () -> Unit,
  data : (Bytes) -> Unit,
  end : () -> Unit,
  error : (String) -> Unit,
) -> Socket =
  #| (path, connected, data, end, error) => {
  #|   let socket;
  #|   try {
  #|     const net = process.getBuiltinModule("node:net");
  #|     socket = net.createConnection({ path, allowHalfOpen: true });
  #|   } catch (e) {
  #|     queueMicrotask(() => error(e.code || e.message));
  #|     return null;
  #|   }
  #|   socket.once("connect", connected);
  #|   socket.on("data", data);
  #|   socket.once("end", end);
  #|   socket.on("error", e => error(e.code || e.message));
  #|   socket.once("close", hadError => {
  #|     if (!hadError && !socket.readableEnded) error("closed without EOF");
  #|   });
  #|   return socket;
  #| }

///|
extern "js" fn write_socket(
  socket : Socket,
  bytes : Bytes,
  complete : () -> Unit,
  error : (String) -> Unit,
) =
  #| (socket, bytes, complete, error) => {
  #|   try {
  #|     socket.write(bytes, err => {
  #|       if (err) error(err.code || err.message);
  #|       else complete();
  #|     });
  #|   } catch (e) {
  #|     error(e.code || e.message);
  #|   }
  #| }

///|
extern "js" fn half_close_socket(
  socket : Socket,
  complete : () -> Unit,
  error : (String) -> Unit,
) =
  #| (socket, complete, error) => {
  #|   try {
  #|     socket.end(() => complete());
  #|   } catch (e) {
  #|     error(e.code || e.message);
  #|   }
  #| }

///|
extern "js" fn destroy_socket(socket : Socket) =
  #| socket => { if (socket !== null) socket.destroy(); }

///|
extern "js" fn start_timer(ms : Int32, callback : () -> Unit) -> Timer =
  #| (ms, callback) => setTimeout(callback, ms)

///|
extern "js" fn stop_timer(timer : Timer) =
  #| timer => clearTimeout(timer)
