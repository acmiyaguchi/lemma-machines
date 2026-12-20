local fennel = require("fennel")
fennel.path = "./src/?.fnl;./?.fnl;" .. fennel.path
fennel["macro-path"] = "./src/?.fnl;" .. fennel["macro-path"]
fennel.install()
