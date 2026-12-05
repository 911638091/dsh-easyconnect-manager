/**
 * EasyConnect 管理器 —— Client 半。
 * 直接在左下角账户（设置）上方放一个紧凑的状态/操作按钮：
 *   宽侧栏：显示「VPN 已连接 / 一键连接」文字 + 状态点
 *   窄侧栏：只显示状态点图标
 * 点击即连接/断开，所有操作经同源本地路由交给 Host 执行。
 */
window.__ModuleLoader__.load({
  id: 'dsh-easyconnect-manager',
  factory(require) {
    const React = require('react');
    const { useState, useEffect, useCallback, useRef } = React;
    const h = React.createElement;

    const API = '/__easyconnect__';
    const POLL_MS = 10000;

    async function call(action) {
      let res;
      try {
        res = await fetch(API, {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({ action }),
        });
      } catch (e) {
        throw new Error('连不上本地服务，请确认插件已启用');
      }
      const text = await res.text();
      let data = null;
      if (text) {
        try { data = JSON.parse(text); } catch (e) { data = null; }
      }
      if (!res.ok) throw new Error((data && data.message) || `服务返回 ${res.status}`);
      if (!data) throw new Error('服务没有返回结果');
      return data;
    }

    const CSS = `
.ec-vpn-btn{display:flex;align-items:center;gap:8px;width:100%;min-height:34px;padding:6px 10px;border:1px solid transparent;border-radius:8px;background:transparent;color:var(--dsw-alias-label-secondary);font-size:12.5px;font-weight:550;cursor:pointer;text-align:left;transition:background .15s,color .15s}
.ec-vpn-btn:hover:not(:disabled){background:var(--dsw-alias-bg-layer-2);color:var(--dsw-alias-label-primary)}
.ec-vpn-btn:disabled{opacity:.6;cursor:default}
.ec-vpn-dot{width:9px;height:9px;border-radius:50%;flex:none;background:var(--dsw-alias-label-tertiary)}
.ec-vpn-btn.on .ec-vpn-dot{background:var(--dsw-alias-state-success-primary);box-shadow:0 0 0 3px color-mix(in srgb, var(--dsw-alias-state-success-primary) 18%, transparent)}
.ec-vpn-btn.busy .ec-vpn-dot{background:var(--dsw-alias-state-warn-primary)}
.ec-vpn-label{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.ec-vpn-rail{width:100%;display:flex;align-items:center;justify-content:center;min-height:34px;border:none;background:transparent;cursor:pointer;color:var(--dsw-alias-label-secondary)}
.ec-vpn-rail .ec-vpn-dot{width:11px;height:11px}
`;

    /** 紧凑操作按钮 */
    function VpnButton(props) {
      const wide = !!(props && props.wide);
      const [connected, setConnected] = useState(false);
      const [installed, setInstalled] = useState(true);
      const [busy, setBusy] = useState(false);
      const [tip, setTip] = useState('');
      const mounted = useRef(true);
      const tipTimer = useRef(null);

      useEffect(() => {
        mounted.current = true;
        return () => {
          mounted.current = false;
          if (tipTimer.current) clearTimeout(tipTimer.current);
        };
      }, []);

      const flash = useCallback((value) => {
        if (tipTimer.current) clearTimeout(tipTimer.current);
        if (!mounted.current) return;
        setTip(value);
        tipTimer.current = setTimeout(() => { if (mounted.current) setTip(''); }, 4000);
      }, []);

      const refresh = useCallback(async () => {
        try {
          const result = await call('status');
          if (!mounted.current || !result.ok) return;
          const state = result.state || {};
          setConnected(!!state.connected);
          setInstalled(state.installed !== false);
        } catch (e) { /* 轮询失败静默，下次再来 */ }
      }, []);

      useEffect(() => { refresh(); }, [refresh]);
      useEffect(() => {
        if (busy) return undefined;
        const timer = setInterval(refresh, POLL_MS);
        return () => clearInterval(timer);
      }, [busy, refresh]);

      const toggle = useCallback(async () => {
        if (busy || !installed) {
          if (!installed) flash('请先安装 EasyConnect 客户端');
          return;
        }
        const action = connected ? 'disconnect' : 'connect';
        setBusy(true);
        flash(connected ? '正在断开…' : '正在连接，请稍候…');
        try {
          const result = await call(action);
          if (!mounted.current) return;
          flash(result.message || (result.ok ? '已完成' : '操作未完成'));
          await refresh();
        } catch (e) {
          if (!mounted.current) return;
          flash(e && e.message ? e.message : String(e));
        } finally {
          if (mounted.current) setBusy(false);
        }
      }, [busy, connected, installed, flash, refresh]);

      const cls = 'ec-vpn-btn' + (connected ? ' on' : '') + (busy ? ' busy' : '');
      const label = busy ? (connected ? '断开中…' : '连接中…')
        : connected ? 'VPN 已连接' : (installed ? '一键连接 VPN' : '未安装 EasyConnect');

      if (!wide) {
        return h('span', null,
          h('style', null, CSS),
          h('button', {
            className: 'ec-vpn-rail' + (connected ? ' on' : ''),
            title: label + (tip ? ' · ' + tip : ''),
            'aria-label': label,
            disabled: busy,
            onClick: toggle,
          }, h('span', { className: 'ec-vpn-dot' + (connected ? ' on' : '') }))
        );
      }

      return h('span', null,
        h('style', null, CSS),
        h('button', {
          className: cls,
          title: tip || label,
          disabled: busy,
          onClick: toggle,
        },
          h('span', { className: 'ec-vpn-dot' }),
          h('span', { className: 'ec-vpn-label' }, tip || label)
        )
      );
    }

    return {
      inject: ['slots'],
      apply(ctx) {
        ctx.effect(() => ctx.slots.inject('sidebar.footer.action', () => ctx.slots.register(
          { name: 'sidebar.footer.action', id: 'vpn-toggle', order: 30, label: 'VPN' },
          VpnButton
        )), 'easyconnect: footer action');
      },
    };
  },
});
