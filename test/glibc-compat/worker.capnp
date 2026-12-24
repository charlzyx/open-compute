using Workerd = import "/workerd/workerd.capnp";

const config :Workerd.Config = (
  services = [ (name = "main", worker = .worker) ],
  sockets = [ ( name = "http", address = "*:8080", http = (), service = "main" ) ]
);

const worker :Workerd.Worker = (
  modules = [(name = "worker.js", esModule = "export default { fetch() { return new Response('glibc228-worker-ok'); } };")],
  compatibilityDate = "2026-09-08",
);
