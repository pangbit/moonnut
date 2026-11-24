///|
async fn main {
  let args = @env.args()
  guard args.length() == 2 else { fail("expected MESSAGE") }
  let output = @env.get_env_var("MOONNUT_NOTIFY_OUTPUT").unwrap()
  let file = @fs.open(
    output,
    mode=@fs.WriteOnly,
    append=true,
    create_mode=@fs.OpenOrCreate,
    permission=0o600,
  )
  defer file.close()
  file.write(args[1] + "\n")
}
