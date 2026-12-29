package harness

import (
	"io/ioutil"
	"os"
	"path/filepath"
	"strings"

	"github.com/sirupsen/logrus"
	"gopkg.in/yaml.v2"

	"github.com/dragonflyoss/Dragonfly/client"
	dfdconfig "github.com/dragonflyoss/Dragonfly/dfdaemon/config"
	"github.com/dragonflyoss/Dragonfly/dfdaemon/proxy"
	dfgetconfig "github.com/dragonflyoss/Dragonfly/dfget/config"
	"github.com/dragonflyoss/Dragonfly/pkg/fileutils"
	"github.com/dragonflyoss/Dragonfly/pkg/netutils"
)

func init() {
	// NewFromConfig logs every rule; keep the fuzz output quiet.
	logrus.SetOutput(ioutil.Discard)
}

// FuzzDfdaemonConfig: the dfdaemon YAML config file (Properties, Regexp, URL, CertPool), then
// the same Validate / proxy construction `dfdaemon` runs on it. dfdaemon always has a registry
// mirror (its default config sets one), so a default is preset the way the real caller has it.
func FuzzDfdaemonConfig(data []byte) int {
	remote, _ := dfdconfig.NewURL("https://index.docker.io")
	cfg := dfdconfig.Properties{RegistryMirror: &dfdconfig.RegistryMirror{Remote: remote}}
	if err := yaml.Unmarshal(data, &cfg); err != nil {
		return 0
	}
	if cfg.RegistryMirror == nil || cfg.RegistryMirror.Remote == nil {
		return 0
	}
	cfg.DFGetConfig()
	if err := cfg.Validate(); err != nil {
		return 0
	}
	if _, err := proxy.NewFromConfig(cfg); err != nil {
		return 0
	}
	return 1
}

// FuzzConfigFile: dfget's Properties.Load (ini and yaml, picked by the first byte the way the
// extension picks it) and pkg/fileutils.LoadYaml, fed through a scratch file in $TMPDIR.
func FuzzConfigFile(data []byte) int {
	if len(data) < 1 {
		return -1
	}
	ext := []string{".yaml", ".ini", ".conf", ".yml"}[data[0]%4]
	dir, err := ioutil.TempDir("", "dfcfg")
	if err != nil {
		panic(err)
	}
	defer os.RemoveAll(dir)
	path := filepath.Join(dir, "config"+ext)
	if err := ioutil.WriteFile(path, data[1:], 0600); err != nil {
		panic(err)
	}
	p := dfgetconfig.NewProperties()
	ok := p.Load(path) == nil
	var out map[string]interface{}
	if fileutils.LoadYaml(path, &out) == nil {
		ok = true
	}
	if !ok {
		return 0
	}
	return 1
}

// FuzzNetutils: URL/host/header helpers fed by dfget flags and the peer protocol. Lines of the
// input: the URL (or host), then the filter / header entries.
func FuzzNetutils(data []byte) int {
	lines := strings.Split(string(data), "\n")
	s := lines[0]
	rest := lines[1:]
	netutils.FilterURLParam(s, rest)
	netutils.ConvertHeaders(rest)
	netutils.ExtractHost(s)
	netutils.GetIPAndPortFromNode(s, 8002)
	netutils.IsValidURL(s)
	netutils.IsValidIP(s)
	netutils.ConvertTimeStringToInt(s)
	if _, _, _, err := client.ParseHost(s); err != nil {
		return 0
	}
	return 1
}
