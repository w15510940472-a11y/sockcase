///|
extern "js" fn cli_args() -> FixedArray[String] =
  #| () => process.argv.slice(2)

///|
extern "js" fn stdout_line(text : String) =
  #| text => process.stdout.write(text + "\n")

///|
extern "js" fn stderr_line(text : String) =
  #| text => process.stderr.write(text + "\n")

///|
extern "js" fn exit_code(code : Int32) =
  #| code => { process.exitCode = code; }

///|
extern "js" fn read_manifest(
  path : String,
  success : (String) -> Unit,
  error : (String) -> Unit,
) =
  #| (path, success, error) => {
  #|   const fs = process.getBuiltinModule("node:fs");
  #|   let fd;
  #|   let source;
  #|   try {
  #|     fd = fs.openSync(path, fs.constants.O_RDONLY | fs.constants.O_NONBLOCK);
  #|     const stat = fs.fstatSync(fd);
  #|     if (!stat.isFile()) throw new Error("manifest must be a regular file");
  #|     const limit = 1024 * 1024;
  #|     if (stat.size > limit) throw new Error("manifest exceeds 1 MiB");
  #|     const bytes = Buffer.alloc(limit + 1);
  #|     let count = 0;
  #|     while (count < bytes.length) {
  #|       const n = fs.readSync(fd, bytes, count, bytes.length - count, null);
  #|       if (n === 0) break;
  #|       count += n;
  #|     }
  #|     if (count > limit) throw new Error("manifest exceeds 1 MiB");
  #|     source = new TextDecoder("utf-8", {fatal: true}).decode(bytes.subarray(0, count));
  #|   } catch (e) {
  #|     error(e.message);
  #|     return;
  #|   } finally {
  #|     if (fd !== undefined) fs.closeSync(fd);
  #|   }
  #|   success(source);
  #| }

///|
extern "js" fn write_output_file(
  path : String,
  content : String,
  success : () -> Unit,
  error : (String) -> Unit,
) =
  #| (path, content, success, error) => {
  #|   const fs = process.getBuiltinModule("node:fs");
  #|   try {
  #|     fs.writeFileSync(path, content, "utf8");
  #|   } catch (e) {
  #|     error(e.message);
  #|     return;
  #|   }
  #|   success();
  #| }
