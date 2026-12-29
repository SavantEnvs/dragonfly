// Package harness holds go-fuzz entry points for Dragonfly's exported parsers.
package harness

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"net/http"
	"net/url"

	"github.com/dragonflyoss/Dragonfly/apis/types"
	"github.com/dragonflyoss/Dragonfly/dfget/config"
	"github.com/dragonflyoss/Dragonfly/pkg/bitmap"
	"github.com/dragonflyoss/Dragonfly/pkg/rangeutils"
	"github.com/dragonflyoss/Dragonfly/pkg/rate"
	"github.com/dragonflyoss/Dragonfly/supernode/daemon/util"

	"github.com/go-openapi/strfmt"
)

// FuzzRange: the "start-end" piece range parsing used by dfget and the supernode.
func FuzzRange(data []byte) int {
	s := string(data)
	rangeutils.CalculatePieceSize(s)
	rangeutils.CalculatePieceNum(s)
	if _, _, err := rangeutils.ParsePieceIndex(s); err != nil {
		return 0
	}
	return 1
}

// FuzzRate: the --locallimit/--totallimit style rate strings.
func FuzzRate(data []byte) int {
	if _, err := rate.ParseRate(string(data)); err != nil {
		return 0
	}
	return 1
}

// FuzzBitmap: the bitmap a peer sends to the supernode. The first 8 bytes pick a
// bit range, the rest is the encoded bitmap.
func FuzzBitmap(data []byte) int {
	if len(data) < 8 {
		return -1
	}
	start := binary.LittleEndian.Uint32(data[0:4])
	end := binary.LittleEndian.Uint32(data[4:8])
	bm, err := bitmap.RestoreBitMap(data[8:])
	if err != nil {
		return 0
	}
	bm.Get(start, end, true)
	bm.Get(start, end, false)
	if err := bm.Set(start, end, true); err != nil {
		return 0
	}
	bm.Encode()
	return 1
}

var sortKeys = map[string]bool{"createTime": true, "id": true, "status": true}

// FuzzFilter: the supernode list API query string (pageNum, pageSize, sortKey, sortDirect).
func FuzzFilter(data []byte) int {
	req := &http.Request{URL: &url.URL{RawQuery: string(data)}}
	if _, err := util.ParseFilter(req, sortKeys); err != nil {
		return 0
	}
	return 1
}

// FuzzNodes: the dfget --node supernode list ("host:port=weight,...").
func FuzzNodes(data []byte) int {
	if _, err := config.ParseNodesString(string(data)); err != nil {
		return 0
	}
	return 1
}

// FuzzAPIRequest: the supernode JSON request bodies. data[0] picks the type, the rest
// is the body; decoded values are validated the way the API handlers do.
func FuzzAPIRequest(data []byte) int {
	if len(data) < 1 {
		return -1
	}
	var v interface {
		Validate(strfmt.Registry) error
	}
	switch data[0] % 9 {
	case 0:
		v = &types.TaskCreateRequest{}
	case 1:
		v = &types.PreheatCreateRequest{}
	case 2:
		v = &types.PeerCreateRequest{}
	case 3:
		v = &types.TaskRegisterRequest{}
	case 4:
		v = &types.PieceUpdateRequest{}
	case 5:
		v = &types.HeartBeatRequest{}
	case 6:
		v = &types.TaskUpdateRequest{}
	case 7:
		v = &types.PiecePullRequest{}
	default:
		v = &types.PieceErrorRequest{}
	}
	dec := json.NewDecoder(bytes.NewReader(data[1:]))
	if err := dec.Decode(v); err != nil {
		return 0
	}
	if err := v.Validate(strfmt.Default); err != nil {
		return 0
	}
	return 1
}
