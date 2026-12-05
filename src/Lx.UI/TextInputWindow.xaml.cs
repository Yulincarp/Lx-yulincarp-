using System.Windows;

namespace Lx.UI;

// 系统文件对话框在 .NET 8 + Win10 1909 上会 0xC0000005 崩（WPF/WinForms 都一样），
// 这里用自绘输入框收路径：从资源管理器复制路径粘贴进来，完全不碰系统对话框组件。
public partial class TextInputWindow : Window
{
    public TextInputWindow()
    {
        InitializeComponent();
    }

    public string? Result { get; private set; }

    public static string? Show(Window owner, string title, string prompt, string initial)
    {
        var window = new TextInputWindow { Owner = owner, Title = title };
        window.PromptText.Text = prompt;
        window.PathBox.Text = initial;
        window.PathBox.SelectAll();
        window.Loaded += (_, _) => window.PathBox.Focus();
        return window.ShowDialog() == true ? window.Result : null;
    }

    private void Ok_Click(object sender, RoutedEventArgs e)
    {
        Result = PathBox.Text.Trim();
        DialogResult = true;
    }

    private void Cancel_Click(object sender, RoutedEventArgs e)
    {
        DialogResult = false;
    }
}
