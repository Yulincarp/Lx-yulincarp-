using Lx.Probe.Net;
using Xunit;

namespace Lx.Tests;

public sealed class ProxyBypassTests
{
    [Theory]
    [InlineData("yulincarp.dpdns.org")]
    [InlineData("mc.yulincarp.dpdns.org")]
    [InlineData("DPDNS.ORG")]
    [InlineData("localhost")]
    [InlineData("127.0.0.1")]
    public void MirrorHosts_BypassProxy(string host) =>
        Assert.True(ProxyConfig.ShouldBypass(host), host + " 应该绕过代理");

    [Theory]
    [InlineData("github.com")]
    [InlineData("api.modrinth.com")]
    [InlineData("notdpdns.org")]
    [InlineData("")]
    [InlineData(null)]
    public void OtherHosts_UseProxy(string? host) =>
        Assert.False(ProxyConfig.ShouldBypass(host), host + " 不该绕过代理");

    [Fact]
    public void BypassList_CoversMirrorAndLocal()
    {
        Assert.Contains("*.dpdns.org", ProxyConfig.BypassHosts);
        Assert.Contains("127.0.0.1", ProxyConfig.BypassHosts);
    }

    // 回归：BypassHosts 里的「*.dpdns.org」不能直接当 WebProxy 的正则列表用，
    // 否则构造时就会抛 Invalid pattern，检查更新直接失败（1.5.1 线上事故）。
    [Fact]
    public void ManualProxy_BuildsClientWithoutThrowing()
    {
        ProxyConfig.Configure("manual", "http://127.0.0.1:7897");
        try
        {
            using var client = ProxyConfig.GetClient(TimeSpan.FromSeconds(5));
            Assert.NotNull(client);
        }
        finally
        {
            ProxyConfig.Configure("system", null);
        }
    }

    [Fact]
    public void SystemProxy_BuildsClientWithoutThrowing()
    {
        ProxyConfig.Configure("system", null);
        try
        {
            using var client = ProxyConfig.GetClient(TimeSpan.FromSeconds(5));
            Assert.NotNull(client);
        }
        finally
        {
            ProxyConfig.Configure("system", null);
        }
    }
}
